variable "aws_region" {
  description = "AWS region for RAG pipeline deployment"
  type        = string
  default     = "ap-south-1"
}

variable "project_name" {
  type    = string
  default = "runbook-rag-pipeline"
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "api_5xx_alarm_topic_arn" {
  description = "Optional ARN of an existing SNS topic for API Gateway 5xx alarm notifications"
  type        = string
  default     = null

  validation {
    condition = var.api_5xx_alarm_topic_arn == null || can(regex(
      "^arn:aws:sns:[a-z0-9-]+:[0-9]{12}:([A-Za-z0-9_-]{1,256}|[A-Za-z0-9_-]{1,251}[.]fifo)$",
      var.api_5xx_alarm_topic_arn
    ))
    error_message = "Provide a valid Amazon SNS topic ARN for the 5xx alarm."
  }
}

variable "github_repository" {
  description = "GitHub org/repo allowed to assume the OIDC deployment role (e.g., Pacman006/automated-runbook-rag-pipeline)"
  type        = string
  default     = "Pacman006/automated-runbook-rag-pipeline"
}

variable "create_github_oidc_provider" {
  description = "Set false if your AWS account already has an IAM OIDC provider for token.actions.githubusercontent.com"
  type        = bool
  default     = true
}

variable "github_oidc_subject_prefix" {
  description = "GitHub's immutable OIDC sub_claim_prefix for the repository, when enabled"
  type        = string
  default     = null

  validation {
    condition = (
      var.github_oidc_subject_prefix == null ||
      can(regex("^repo:[A-Za-z0-9_.-]+@[0-9]+/[A-Za-z0-9_.-]+@[0-9]+$", var.github_oidc_subject_prefix))
    )
    error_message = "Use the immutable prefix from GitHub, in the form repo:owner@owner-id/repo@repo-id."
  }
}

variable "llm_provider" {
  description = "Answer backend for /ask: 'extractive_fallback' or 'bedrock'"
  type        = string
  default     = "extractive_fallback"
  validation {
    condition     = contains(["extractive_fallback", "bedrock"], var.llm_provider)
    error_message = "Set llm_provider to extractive_fallback or bedrock."
  }
}

variable "customer_managed_kms_key_arn" {
  description = "ARN of an existing customer-managed KMS key for S3 objects, CloudWatch logs, and Lambda configuration"
  type        = string
  default     = null

  validation {
    condition = (
      var.customer_managed_kms_key_arn == null ||
      can(regex("^arn:aws:kms:[a-z0-9-]+:[0-9]{12}:key/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|mrk-[0-9a-f]{32})$", var.customer_managed_kms_key_arn))
    )
    error_message = "Use the full AWS KMS key ARN. Leave this unset to use service-managed encryption."
  }
}

variable "s3_access_log_bucket_name" {
  description = "Name of an existing same-account, same-Region S3 bucket for server access logs"
  type        = string
  default     = null

  validation {
    condition = (
      var.s3_access_log_bucket_name == null ||
      can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.s3_access_log_bucket_name))
    )
    error_message = "Use the destination bucket name. Leave this unset to disable S3 server access logging."
  }
}

variable "lambda_reserved_concurrency" {
  description = "Optional positive reserved concurrency limits keyed by ingest or query"
  type        = map(number)
  default     = {}
  nullable    = false

  validation {
    condition = alltrue([
      for function, limit in var.lambda_reserved_concurrency :
      contains(["ingest", "query"], function) && try(limit > 0 && limit == floor(limit), false)
    ])
    error_message = "Use ingest or query as keys and positive integers as limits. Omit a key to use shared concurrency."
  }
}

variable "lambda_code_signing" {
  description = "Existing Lambda code signing configuration and paths to the two pre-signed deployment ZIPs"
  type = object({
    config_arn      = string
    ingest_zip_path = string
    query_zip_path  = string
  })
  default = null

  validation {
    condition = var.lambda_code_signing == null ? true : can(regex(
      "^arn:aws:lambda:[a-z0-9-]+:[0-9]{12}:code-signing-config:csc-[a-z0-9]+$",
      var.lambda_code_signing.config_arn,
    ))
    error_message = "Use the full ARN of a Lambda code signing configuration."
  }

  validation {
    condition = var.lambda_code_signing == null ? true : try(
      abspath(var.lambda_code_signing.ingest_zip_path) != abspath(var.lambda_code_signing.query_zip_path) &&
      alltrue([
        for path in [var.lambda_code_signing.ingest_zip_path, var.lambda_code_signing.query_zip_path] :
        endswith(lower(path), ".zip") && fileexists(path)
      ]),
      false,
    )
    error_message = "Provide separate existing .zip files for the signed ingest and query packages."
  }
}

variable "lambda_vpc" {
  description = "Existing subnet and security group IDs for both Lambdas, with optional detach mode"
  type = object({
    subnet_ids         = set(string)
    security_group_ids = set(string)
    attach             = optional(bool, true)
  })
  default = null

  validation {
    condition = var.lambda_vpc == null ? true : try(
      length(var.lambda_vpc.subnet_ids) >= 1 && length(var.lambda_vpc.subnet_ids) <= 16 &&
      length(var.lambda_vpc.security_group_ids) >= 1 && length(var.lambda_vpc.security_group_ids) <= 5 &&
      alltrue([for id in var.lambda_vpc.subnet_ids : can(regex("^subnet-([0-9a-f]{8}|[0-9a-f]{17})$", id))]) &&
      alltrue([for id in var.lambda_vpc.security_group_ids : can(regex("^sg-([0-9a-f]{8}|[0-9a-f]{17})$", id))]),
      false,
    )
    error_message = "Supply 1 to 16 existing subnet IDs and 1 to 5 existing security group IDs."
  }
}

variable "bedrock_llm_model_id" {
  description = "Amazon Bedrock model ID when llm_provider = 'bedrock'"
  type        = string
  default     = "amazon.nova-micro-v1:0"
}

variable "enable_bedrock_kb" {
  description = "Create optional IAM scaffolding for a separately provisioned Bedrock Knowledge Base"
  type        = bool
  default     = false
}
