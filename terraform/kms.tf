data "aws_kms_key" "pipeline" {
  count  = var.customer_managed_kms_key_arn == null ? 0 : 1
  key_id = var.customer_managed_kms_key_arn

  lifecycle {
    postcondition {
      condition = (
        startswith(self.arn, "arn:aws:kms:${var.aws_region}:${data.aws_caller_identity.current.account_id}:key/") &&
        self.key_manager == "CUSTOMER" &&
        self.key_spec == "SYMMETRIC_DEFAULT" &&
        self.key_usage == "ENCRYPT_DECRYPT" &&
        self.enabled
      )
      error_message = "The KMS key must be enabled, customer-managed, symmetric, and in the deployment account and Region."
    }
  }
}

locals {
  customer_managed_kms_key   = one(data.aws_kms_key.pipeline[*].arn)
  runbook_object_arn_pattern = "${aws_s3_bucket.runbooks.arn}/runbooks/*"
  index_object_arn_pattern   = "${aws_s3_bucket.runbooks.arn}/index/*"

  s3_kms_role_access = {
    sync = {
      role = aws_iam_role.github_actions_rag.name
      operations = {
        Decrypt         = [local.runbook_object_arn_pattern]
        GenerateDataKey = [local.runbook_object_arn_pattern]
      }
    }
    ingest = {
      role = aws_iam_role.ingest_lambda.name
      operations = {
        Decrypt         = [local.runbook_object_arn_pattern, local.index_object_arn_pattern]
        GenerateDataKey = [local.index_object_arn_pattern]
      }
    }
    query = {
      role = aws_iam_role.query_lambda.name
      operations = {
        Decrypt = [local.index_object_arn_pattern]
      }
    }
  }

  lambda_log_roles = {
    ingest = aws_iam_role.ingest_lambda.name
    query  = aws_iam_role.query_lambda.name
  }
}

resource "aws_iam_role_policy" "s3_kms" {
  for_each = {
    for name, access in local.s3_kms_role_access : name => access
    if var.customer_managed_kms_key_arn != null
  }

  name = "${var.project_name}-${each.key}-s3-kms"
  role = each.value.role
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      for operation, object_arns in each.value.operations : {
        Effect   = "Allow"
        Action   = "kms:${operation}"
        Resource = local.customer_managed_kms_key
        Condition = {
          StringEquals = { "kms:ViaService" = "s3.${var.aws_region}.amazonaws.com" }
          StringLike   = { "kms:EncryptionContext:aws:s3:arn" = object_arns }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "lambda_logs_kms" {
  for_each = var.customer_managed_kms_key_arn == null ? {} : local.lambda_log_roles

  name = "${var.project_name}-${each.key}-logs-kms"
  role = each.value
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["kms:Encrypt", "kms:Decrypt", "kms:GenerateDataKey*", "kms:ReEncrypt*"]
        Resource = local.customer_managed_kms_key
        Condition = {
          StringEquals = { "kms:ViaService" = "logs.${var.aws_region}.amazonaws.com" }
          ArnEquals    = { "kms:EncryptionContext:aws:logs:arn" = aws_cloudwatch_log_group.lambda[each.key].arn }
        }
      },
      {
        Effect   = "Allow"
        Action   = "kms:DescribeKey"
        Resource = local.customer_managed_kms_key
        Condition = {
          StringEquals = { "kms:ViaService" = "logs.${var.aws_region}.amazonaws.com" }
        }
      }
    ]
  })
}
