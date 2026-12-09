# All Terraform providers in this suite are mocked. Every run only evaluates a plan.
# The synthetic ZIP fixtures exercise file selection and hashing.
variables {
  aws_region   = "ap-southeast-2"
  project_name = "offline-runbook-rag"
}

mock_provider "aws" {
  override_during = plan

  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }

  mock_data "aws_kms_key" {
    defaults = {
      arn         = "arn:aws:kms:ap-southeast-2:123456789012:key/01234567-89ab-4def-8123-456789abcdef"
      enabled     = true
      key_manager = "CUSTOMER"
      key_spec    = "SYMMETRIC_DEFAULT"
      key_usage   = "ENCRYPT_DECRYPT"
    }
  }

  mock_data "aws_s3_bucket" {
    defaults = { region = "ap-southeast-2" }
  }

  mock_data "aws_lambda_code_signing_config" {
    defaults = { policies = [{ untrusted_artifact_on_deployment = "Enforce" }] }
  }

  mock_resource "aws_s3_bucket" {
    defaults = {
      id  = "offline-runbook-rag-deadbeef"
      arn = "arn:aws:s3:::offline-runbook-rag-deadbeef"
    }
  }

  mock_resource "aws_sqs_queue" {
    defaults = { arn = "arn:aws:sqs:ap-southeast-2:123456789012:offline-ingest-failures" }
  }

  mock_resource "aws_apigatewayv2_api" {
    defaults = {
      id            = "offlineapi"
      execution_arn = "arn:aws:execute-api:ap-southeast-2:123456789012:offlineapi"
    }
  }

  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:ap-southeast-2:123456789012:log-group:/aws/apigateway/offline-runbook-rag" }
  }

  mock_resource "aws_lambda_function" {
    defaults = { invoke_arn = "arn:aws:apigateway:ap-southeast-2:lambda:path/2015-03-31/functions/arn:aws:lambda:ap-southeast-2:123456789012:function:offline-runbook-rag/invocations" }
  }
}

mock_provider "random" {
  override_during = plan

  mock_resource "random_id" {
    defaults = { hex = "deadbeef" }
  }
}

mock_provider "archive" {
  override_during = plan

  mock_data "archive_file" {
    defaults = { output_base64sha256 = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" }
  }
}

override_resource {
  target          = aws_cloudwatch_log_group.lambda["ingest"]
  override_during = plan
  values          = { arn = "arn:aws:logs:ap-southeast-2:123456789012:log-group:/aws/lambda/offline-runbook-rag-ingest" }
}

override_resource {
  target          = aws_cloudwatch_log_group.lambda["query"]
  override_during = plan
  values          = { arn = "arn:aws:logs:ap-southeast-2:123456789012:log-group:/aws/lambda/offline-runbook-rag-query" }
}

run "default_plan_uses_service_controls_and_managed_networking" {
  command = plan

  assert {
    condition = (
      one(aws_lambda_function.query.environment).variables.LLM_PROVIDER == "extractive_fallback" &&
      one(aws_lambda_function.ingest.environment).variables.INDEX_MODE == "free_tier_s3" &&
      output.deployment_region == var.aws_region &&
      length(aws_iam_role.bedrock_kb_role) == 0 &&
      alltrue([
        for policy in [aws_iam_role_policy.ingest_least_priv.policy, aws_iam_role_policy.query_least_priv.policy] :
        alltrue([
          for statement in jsondecode(policy).Statement :
          !contains(statement.Action, "bedrock:InvokeModel")
        ])
      ])
    )
    error_message = "Default plans must use extractive responses and omit Bedrock invocation and Knowledge Base IAM."
  }

  assert {
    condition = (
      one(one(aws_s3_bucket_server_side_encryption_configuration.runbooks.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256" &&
      aws_s3_bucket.runbooks.force_destroy &&
      length(data.aws_kms_key.pipeline) == 0 &&
      length(aws_iam_role_policy.s3_kms) == 0 &&
      length(aws_iam_role_policy.lambda_logs_kms) == 0 &&
      alltrue([for group in aws_cloudwatch_log_group.lambda : group.kms_key_id == null]) &&
      aws_cloudwatch_log_group.api_access.kms_key_id == null &&
      length(aws_s3_bucket_logging.runbooks) == 0
    )
    error_message = "Default plans must retain service encryption and omit external S3 access logging."
  }

  assert {
    condition = (
      length(data.archive_file.ingest_zip) == 1 &&
      length(data.archive_file.query_zip) == 1 &&
      length(data.aws_lambda_code_signing_config.pipeline) == 0 &&
      length(aws_iam_role_policy.lambda_vpc) == 0 &&
      alltrue([
        for function in [aws_lambda_function.ingest, aws_lambda_function.query] :
        function.kms_key_arn == null &&
        function.code_signing_config_arn == null &&
        function.reserved_concurrent_executions == -1 &&
        try(length(function.vpc_config), 0) == 0
      ])
    )
    error_message = "Default plans must package both Lambdas locally and retain shared concurrency and managed networking."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.api_5xx.namespace == "AWS/ApiGateway" &&
      aws_cloudwatch_metric_alarm.api_5xx.metric_name == "5xx" &&
      aws_cloudwatch_metric_alarm.api_5xx.dimensions["ApiId"] == aws_apigatewayv2_api.rag_api.id &&
      aws_cloudwatch_metric_alarm.api_5xx.statistic == "Sum" &&
      aws_cloudwatch_metric_alarm.api_5xx.period == 60 &&
      aws_cloudwatch_metric_alarm.api_5xx.threshold == 1 &&
      aws_cloudwatch_metric_alarm.api_5xx.treat_missing_data == "notBreaching" &&
      length(aws_cloudwatch_metric_alarm.api_5xx.alarm_actions) == 0 &&
      length(aws_lambda_function.query.dead_letter_config) == 0 &&
      one(aws_lambda_function.ingest.dead_letter_config).target_arn == aws_sqs_queue.ingest_failures.arn
    )
    error_message = "Default plans must alarm on HTTP 5xx without an SNS destination and retain the ingest failure queue."
  }
}

run "bedrock_mode_grants_only_the_configured_models" {
  command = plan

  variables {
    llm_provider         = "bedrock"
    bedrock_llm_model_id = "amazon.nova-lite-v1:0"
  }

  assert {
    condition = (
      one(aws_lambda_function.ingest.environment).variables.INDEX_MODE == "bedrock" &&
      one(aws_lambda_function.query.environment).variables.LLM_PROVIDER == "bedrock" &&
      one([
        for statement in jsondecode(aws_iam_role_policy.ingest_least_priv.policy).Statement :
        statement.Resource if statement.Effect == "Allow" && contains(statement.Action, "bedrock:InvokeModel")
      ]) == "arn:aws:bedrock:ap-southeast-2::foundation-model/amazon.titan-embed-text-v2:0" &&
      one([
        for statement in jsondecode(aws_iam_role_policy.query_least_priv.policy).Statement :
        statement.Resource if statement.Effect == "Allow" && contains(statement.Action, "bedrock:InvokeModel")
      ]) == "arn:aws:bedrock:ap-southeast-2::foundation-model/amazon.nova-lite-v1:0"
    )
    error_message = "Bedrock mode must keep the existing model-specific permissions for ingestion and query."
  }
}

run "production_preserves_runbook_bucket_objects" {
  command = plan

  variables {
    environment = "production"
  }

  assert {
    condition = (
      !aws_s3_bucket.runbooks.force_destroy &&
      one(aws_s3_bucket_versioning.runbooks.versioning_configuration).status == "Enabled" &&
      aws_apigatewayv2_route.ask.authorization_type == "AWS_IAM"
    )
    error_message = "Production must preserve bucket versions on teardown and require IAM-authenticated API calls."
  }
}

run "opt_in_plan_enables_security_controls_and_vpc_attachment" {
  command = plan

  variables {
    api_5xx_alarm_topic_arn      = "arn:aws:sns:ap-southeast-2:123456789012:runbook-alerts"
    customer_managed_kms_key_arn = "arn:aws:kms:ap-southeast-2:123456789012:key/01234567-89ab-4def-8123-456789abcdef"
    s3_access_log_bucket_name    = "offline-access-logs"
    lambda_reserved_concurrency  = { ingest = 2, query = 4 }
    lambda_code_signing = {
      config_arn      = "arn:aws:lambda:ap-southeast-2:123456789012:code-signing-config:csc-0123456789abcdef0"
      ingest_zip_path = "plan-tests/fixtures/ingest.zip"
      query_zip_path  = "plan-tests/fixtures/query.zip"
    }
    lambda_vpc = {
      subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
      security_group_ids = ["sg-0123456789abcdef0"]
    }
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.api_5xx.actions_enabled &&
      toset(aws_cloudwatch_metric_alarm.api_5xx.alarm_actions) == toset([var.api_5xx_alarm_topic_arn]) &&
      length(coalesce(aws_cloudwatch_metric_alarm.api_5xx.ok_actions, toset([]))) == 0 &&
      length(coalesce(aws_cloudwatch_metric_alarm.api_5xx.insufficient_data_actions, toset([]))) == 0
    )
    error_message = "The API alarm must notify only the configured SNS topic when it enters ALARM."
  }

  assert {
    condition = (
      one(one(aws_s3_bucket_server_side_encryption_configuration.runbooks.rule).apply_server_side_encryption_by_default).sse_algorithm == "aws:kms" &&
      one(one(aws_s3_bucket_server_side_encryption_configuration.runbooks.rule).apply_server_side_encryption_by_default).kms_master_key_id == var.customer_managed_kms_key_arn &&
      aws_lambda_function.ingest.kms_key_arn == var.customer_managed_kms_key_arn &&
      aws_lambda_function.query.kms_key_arn == var.customer_managed_kms_key_arn &&
      aws_cloudwatch_log_group.api_access.kms_key_id == var.customer_managed_kms_key_arn &&
      alltrue([for group in aws_cloudwatch_log_group.lambda : group.kms_key_id == var.customer_managed_kms_key_arn]) &&
      length(aws_iam_role_policy.s3_kms) == 3 &&
      length(aws_iam_role_policy.lambda_logs_kms) == 2
    )
    error_message = "The customer key and corresponding execution-role policies must be wired to S3, Lambda, and CloudWatch Logs."
  }

  assert {
    condition = (
      one(aws_s3_bucket_logging.runbooks).target_bucket == var.s3_access_log_bucket_name &&
      one(aws_s3_bucket_logging.runbooks).bucket == aws_s3_bucket.runbooks.id &&
      one(aws_s3_bucket_logging.runbooks).target_prefix == "s3-access/offline-runbook-rag/" &&
      one(one(one(aws_s3_bucket_logging.runbooks).target_object_key_format).partitioned_prefix).partition_date_source == "EventTime"
    )
    error_message = "S3 logging must use the supplied destination and the documented event-date prefix."
  }

  assert {
    condition = (
      length(data.archive_file.ingest_zip) == 0 &&
      length(data.archive_file.query_zip) == 0 &&
      aws_lambda_function.ingest.code_signing_config_arn == var.lambda_code_signing.config_arn &&
      aws_lambda_function.query.code_signing_config_arn == var.lambda_code_signing.config_arn &&
      aws_lambda_function.ingest.filename == abspath(var.lambda_code_signing.ingest_zip_path) &&
      aws_lambda_function.query.filename == abspath(var.lambda_code_signing.query_zip_path) &&
      aws_lambda_function.ingest.source_code_hash == filebase64sha256(var.lambda_code_signing.ingest_zip_path) &&
      aws_lambda_function.query.source_code_hash == filebase64sha256(var.lambda_code_signing.query_zip_path)
    )
    error_message = "Each Lambda must use its supplied ZIP, exact ZIP hash, and enforcing Lambda code signing configuration."
  }

  assert {
    condition = (
      aws_lambda_function.ingest.reserved_concurrent_executions == 2 &&
      aws_lambda_function.query.reserved_concurrent_executions == 4 &&
      alltrue([
        for function in [aws_lambda_function.ingest, aws_lambda_function.query] :
        toset(one(function.vpc_config).subnet_ids) == var.lambda_vpc.subnet_ids &&
        toset(one(function.vpc_config).security_group_ids) == var.lambda_vpc.security_group_ids
      ])
    )
    error_message = "Both Lambdas must use the selected VPC and reserved concurrency."
  }

  assert {
    condition = (
      length(aws_iam_role_policy.lambda_vpc) == 2 &&
      alltrue([
        for name, policy in aws_iam_role_policy.lambda_vpc :
        length(jsondecode(policy.policy).Statement) == 2 &&
        one([
          for statement in jsondecode(policy.policy).Statement :
          statement.Resource == "*" && !can(statement.Condition) &&
          toset(statement.Action) == toset([
            "ec2:CreateNetworkInterface",
            "ec2:DescribeNetworkInterfaces",
            "ec2:DescribeSubnets",
            "ec2:DeleteNetworkInterface",
            "ec2:AssignPrivateIpAddresses",
            "ec2:UnassignPrivateIpAddresses",
          ])
          if statement.Effect == "Allow"
        ]) &&
        one([
          for statement in jsondecode(policy.policy).Statement :
          statement.Resource == "*" &&
          toset(statement.Action) == toset([
            "ec2:CreateNetworkInterface",
            "ec2:DescribeNetworkInterfaces",
            "ec2:DescribeSubnets",
            "ec2:DeleteNetworkInterface",
            "ec2:AssignPrivateIpAddresses",
            "ec2:UnassignPrivateIpAddresses",
            "ec2:DetachNetworkInterface",
          ]) &&
          jsonencode(statement.Condition) == jsonencode({
            ArnEquals = {
              "lambda:SourceFunctionArn" = "arn:aws:lambda:ap-southeast-2:123456789012:function:offline-runbook-rag-${name}"
            }
          })
          if statement.Effect == "Deny"
        ])
      ])
    )
    error_message = "Each execution-role policy must allow the documented Lambda network actions and deny them from its own function code."
  }
}

run "vpc_detach_retains_network_interface_permissions" {
  command = plan

  variables {
    lambda_vpc = {
      subnet_ids         = ["subnet-0123456789abcdef0"]
      security_group_ids = ["sg-0123456789abcdef0"]
      attach             = false
    }
  }

  assert {
    condition = (
      try(length(aws_lambda_function.ingest.vpc_config), 0) == 0 &&
      try(length(aws_lambda_function.query.vpc_config), 0) == 0 &&
      length(aws_iam_role_policy.lambda_vpc) == 2
    )
    error_message = "The detach plan must retain Lambda permissions for network interface cleanup."
  }
}

run "reject_aws_managed_kms_key" {
  command = plan

  variables {
    customer_managed_kms_key_arn = "arn:aws:kms:ap-southeast-2:123456789012:key/01234567-89ab-4def-8123-456789abcdef"
  }

  override_data {
    target          = data.aws_kms_key.pipeline[0]
    override_during = plan
    values          = { key_manager = "AWS" }
  }

  expect_failures = [data.aws_kms_key.pipeline[0]]
}

run "reject_cross_region_log_bucket" {
  command = plan

  variables {
    s3_access_log_bucket_name = "offline-access-logs"
  }

  override_data {
    target          = data.aws_s3_bucket.access_logs[0]
    override_during = plan
    values          = { region = "us-east-1" }
  }

  expect_failures = [data.aws_s3_bucket.access_logs[0]]
}

run "reject_source_bucket_as_log_destination" {
  command = plan

  variables {
    s3_access_log_bucket_name = "offline-runbook-rag-deadbeef"
  }

  expect_failures = [aws_s3_bucket_logging.runbooks[0]]
}

run "reject_warning_only_code_signing" {
  command = plan

  variables {
    lambda_code_signing = {
      config_arn      = "arn:aws:lambda:ap-southeast-2:123456789012:code-signing-config:csc-0123456789abcdef0"
      ingest_zip_path = "plan-tests/fixtures/ingest.zip"
      query_zip_path  = "plan-tests/fixtures/query.zip"
    }
  }

  override_data {
    target          = data.aws_lambda_code_signing_config.pipeline[0]
    override_during = plan
    values          = { policies = [{ untrusted_artifact_on_deployment = "Warn" }] }
  }

  expect_failures = [data.aws_lambda_code_signing_config.pipeline[0]]
}

run "reject_zero_reserved_concurrency" {
  command = plan

  variables {
    lambda_reserved_concurrency = { ingest = 0 }
  }

  expect_failures = [var.lambda_reserved_concurrency]
}

run "reject_vpc_without_security_groups" {
  command = plan

  variables {
    lambda_vpc = {
      subnet_ids         = ["subnet-0123456789abcdef0"]
      security_group_ids = []
    }
  }

  expect_failures = [var.lambda_vpc]
}

run "reject_non_sns_alarm_destination" {
  command = plan

  variables {
    api_5xx_alarm_topic_arn = "arn:aws:sqs:ap-southeast-2:123456789012:runbook-alerts"
  }

  expect_failures = [var.api_5xx_alarm_topic_arn]
}

run "reject_cross_region_alarm_topic" {
  command = plan

  variables {
    api_5xx_alarm_topic_arn = "arn:aws:sns:ap-southeast-1:123456789012:runbook-alerts"
  }

  expect_failures = [aws_cloudwatch_metric_alarm.api_5xx]
}
