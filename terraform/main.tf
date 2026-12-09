resource "random_id" "bucket_suffix" {
  byte_length = 4
}

# ==============================================================================
# 1. Amazon S3 Runbook & Index Storage (Encrypted, Versioned, Private)
# ==============================================================================
resource "aws_s3_bucket" "runbooks" {
  bucket        = "${var.project_name}-${random_id.bucket_suffix.hex}"
  force_destroy = !contains(["prod", "production"], lower(trimspace(coalesce(var.environment, "dev"))))
}

resource "aws_s3_bucket_public_access_block" "runbooks" {
  bucket                  = aws_s3_bucket.runbooks.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "runbooks" {
  bucket = aws_s3_bucket.runbooks.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "runbooks" {
  bucket     = aws_s3_bucket.runbooks.id
  depends_on = [aws_s3_bucket_versioning.runbooks]

  rule {
    id     = "expire-old-index-versions"
    status = "Enabled"

    filter {
      prefix = "index/"
    }

    noncurrent_version_expiration {
      noncurrent_days = 30
    }
  }

  rule {
    id     = "abort-incomplete-uploads"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "runbooks" {
  bucket = aws_s3_bucket.runbooks.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = var.customer_managed_kms_key_arn == null ? "AES256" : "aws:kms"
      kms_master_key_id = local.customer_managed_kms_key
    }
    # Per-object encryption context lets the KMS policies follow the S3 prefix permissions.
    bucket_key_enabled = false
  }
}

resource "aws_s3_bucket_policy" "require_https" {
  bucket = aws_s3_bucket.runbooks.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.runbooks.arn, "${aws_s3_bucket.runbooks.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })
}

# ==============================================================================
# 2. Packaging & Least-Privilege IAM Roles for Ingest & Query Lambdas
# ==============================================================================
data "archive_file" "ingest_zip" {
  count       = local.use_signed_lambda_packages ? 0 : 1
  type        = "zip"
  source_file = "${path.module}/../src/ingest/handler.py"
  output_path = "${path.module}/ingest_lambda.zip"
}

data "archive_file" "query_zip" {
  count       = local.use_signed_lambda_packages ? 0 : 1
  type        = "zip"
  source_file = "${path.module}/../src/query/handler.py"
  output_path = "${path.module}/query_lambda.zip"
}

resource "aws_sqs_queue" "ingest_failures" {
  name                      = "${var.project_name}-ingest-failures"
  message_retention_seconds = 1209600 # 14 days
  sqs_managed_sse_enabled   = true
}

resource "aws_sqs_queue_policy" "ingest_failures_require_https" {
  queue_url = aws_sqs_queue.ingest_failures.url
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Deny"
      Principal = "*"
      Action    = "sqs:*"
      Resource  = aws_sqs_queue.ingest_failures.arn
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })
}

resource "aws_iam_role" "ingest_lambda" {
  name = "${var.project_name}-ingest-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "ingest_least_priv" {
  name = "${var.project_name}-ingest-policy"
  role = aws_iam_role.ingest_lambda.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.lambda["ingest"].arn}:*"
      },
      {
        Effect   = "Allow"
        Action   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["sqs:SendMessage"]
        Resource = aws_sqs_queue.ingest_failures.arn
      },
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = aws_s3_bucket.runbooks.arn
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = local.runbook_object_arn_pattern
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = local.index_object_arn_pattern
      }
      ], var.llm_provider == "bedrock" ? [
      {
        Effect   = "Allow"
        Action   = ["bedrock:InvokeModel"]
        Resource = "arn:aws:bedrock:${var.aws_region}::foundation-model/amazon.titan-embed-text-v2:0"
      }
    ] : [])
  })
}

resource "aws_iam_role" "query_lambda" {
  name = "${var.project_name}-query-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "query_least_priv" {
  name = "${var.project_name}-query-policy"
  role = aws_iam_role.query_lambda.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.lambda["query"].arn}:*"
      },
      {
        Effect   = "Allow"
        Action   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = local.index_object_arn_pattern
      }
      ], var.llm_provider == "bedrock" ? [
      {
        Effect   = "Allow"
        Action   = ["bedrock:InvokeModel"]
        Resource = "arn:aws:bedrock:${var.aws_region}::foundation-model/${var.bedrock_llm_model_id}"
      }
    ] : [])
  })
}

# ==============================================================================
# 3. Lambda Functions + S3 Event Notification Trigger
# ==============================================================================
resource "aws_lambda_function" "ingest" {
  function_name                  = "${var.project_name}-ingest"
  role                           = aws_iam_role.ingest_lambda.arn
  handler                        = "handler.lambda_handler"
  runtime                        = "python3.11"
  filename                       = local.use_signed_lambda_packages ? abspath(var.lambda_code_signing.ingest_zip_path) : data.archive_file.ingest_zip[0].output_path
  source_code_hash               = local.use_signed_lambda_packages ? filebase64sha256(var.lambda_code_signing.ingest_zip_path) : data.archive_file.ingest_zip[0].output_base64sha256
  code_signing_config_arn        = local.lambda_code_signing_arn
  timeout                        = 30
  memory_size                    = 256
  reserved_concurrent_executions = lookup(var.lambda_reserved_concurrency, "ingest", -1)
  kms_key_arn                    = local.customer_managed_kms_key
  depends_on                     = [aws_iam_role_policy.ingest_least_priv, aws_iam_role_policy.s3_kms, aws_iam_role_policy.lambda_logs_kms, aws_iam_role_policy.lambda_vpc]

  dynamic "vpc_config" {
    for_each = local.lambda_vpc_config
    content {
      subnet_ids         = vpc_config.value.subnet_ids
      security_group_ids = vpc_config.value.security_group_ids
    }
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.ingest_failures.arn
  }

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = {
      RUNBOOKS_BUCKET = aws_s3_bucket.runbooks.id
      INDEX_KEY       = "index/runbook_chunks.json"
      INDEX_MODE      = var.llm_provider == "bedrock" ? "bedrock" : "free_tier_s3"
    }
  }
}

resource "aws_lambda_permission" "allow_s3_ingest" {
  statement_id   = "AllowExecutionFromS3Runbooks"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.ingest.function_name
  principal      = "s3.amazonaws.com"
  source_arn     = aws_s3_bucket.runbooks.arn
  source_account = data.aws_caller_identity.current.account_id
}

resource "aws_s3_bucket_notification" "runbooks_trigger" {
  bucket     = aws_s3_bucket.runbooks.id
  depends_on = [aws_lambda_permission.allow_s3_ingest]

  lambda_function {
    lambda_function_arn = aws_lambda_function.ingest.arn
    events              = ["s3:ObjectCreated:*", "s3:ObjectRemoved:*"]
    filter_prefix       = "runbooks/"
    filter_suffix       = ".md"
  }
}

resource "aws_lambda_function" "query" {
  function_name                  = "${var.project_name}-query"
  role                           = aws_iam_role.query_lambda.arn
  handler                        = "handler.lambda_handler"
  runtime                        = "python3.11"
  filename                       = local.use_signed_lambda_packages ? abspath(var.lambda_code_signing.query_zip_path) : data.archive_file.query_zip[0].output_path
  source_code_hash               = local.use_signed_lambda_packages ? filebase64sha256(var.lambda_code_signing.query_zip_path) : data.archive_file.query_zip[0].output_base64sha256
  code_signing_config_arn        = local.lambda_code_signing_arn
  timeout                        = 30
  memory_size                    = 256
  reserved_concurrent_executions = lookup(var.lambda_reserved_concurrency, "query", -1)
  kms_key_arn                    = local.customer_managed_kms_key
  depends_on                     = [aws_iam_role_policy.query_least_priv, aws_iam_role_policy.s3_kms, aws_iam_role_policy.lambda_logs_kms, aws_iam_role_policy.lambda_vpc]

  dynamic "vpc_config" {
    for_each = local.lambda_vpc_config
    content {
      subnet_ids         = vpc_config.value.subnet_ids
      security_group_ids = vpc_config.value.security_group_ids
    }
  }

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = {
      RUNBOOKS_BUCKET      = aws_s3_bucket.runbooks.id
      INDEX_KEY            = "index/runbook_chunks.json"
      LLM_PROVIDER         = var.llm_provider
      BEDROCK_LLM_MODEL_ID = var.bedrock_llm_model_id
    }
  }
}

# ==============================================================================
# 4. API Gateway HTTP API exposing POST /ask
# ==============================================================================
resource "aws_apigatewayv2_api" "rag_api" {
  name          = "${var.project_name}-api"
  protocol_type = "HTTP"
}

resource "aws_apigatewayv2_integration" "query_lambda" {
  api_id                 = aws_apigatewayv2_api.rag_api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.query.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "ask" {
  api_id             = aws_apigatewayv2_api.rag_api.id
  route_key          = "POST /ask"
  target             = "integrations/${aws_apigatewayv2_integration.query_lambda.id}"
  authorization_type = "AWS_IAM"
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.rag_api.id
  name        = "$default"
  auto_deploy = true

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.api_access.arn
    format = jsonencode({
      requestId          = "$context.requestId"
      requestTimeEpoch   = "$context.requestTimeEpoch"
      routeKey           = "$context.routeKey"
      status             = "$context.status"
      integrationStatus  = "$context.integration.integrationStatus"
      integrationLatency = "$context.integration.latency"
      responseLatency    = "$context.responseLatency"
    })
  }
}

resource "aws_lambda_permission" "apigw_invoke_query" {
  statement_id  = "AllowExecutionFromAPIGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.query.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.rag_api.execution_arn}/*/POST/ask"
}

resource "aws_cloudwatch_log_group" "lambda" {
  for_each          = toset(["ingest", "query"])
  name              = "/aws/lambda/${var.project_name}-${each.key}"
  retention_in_days = 365
  kms_key_id        = local.customer_managed_kms_key
}

resource "aws_cloudwatch_log_group" "api_access" {
  name              = "/aws/apigateway/${var.project_name}"
  retention_in_days = 365
  kms_key_id        = local.customer_managed_kms_key
}

resource "aws_cloudwatch_metric_alarm" "lambda_errors" {
  for_each            = aws_cloudwatch_log_group.lambda
  alarm_name          = "${var.project_name}-${each.key}-errors"
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  dimensions          = { FunctionName = "${var.project_name}-${each.key}" }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
}

resource "aws_cloudwatch_metric_alarm" "api_5xx" {
  alarm_name          = "${var.project_name}-api-5xx"
  alarm_description   = "HTTP 5xx responses from the runbook API"
  namespace           = "AWS/ApiGateway"
  metric_name         = "5xx"
  dimensions          = { ApiId = aws_apigatewayv2_api.rag_api.id }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = var.api_5xx_alarm_topic_arn == null ? [] : [var.api_5xx_alarm_topic_arn]
  actions_enabled     = true

  lifecycle {
    precondition {
      condition = var.api_5xx_alarm_topic_arn == null ? true : startswith(
        var.api_5xx_alarm_topic_arn, "arn:aws:sns:${var.aws_region}:"
      )
      error_message = "The 5xx alarm SNS topic must be in the deployment Region."
    }
  }
}
