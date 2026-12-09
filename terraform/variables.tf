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

variable "llm_provider" {
  description = "Answer backend for /ask: 'extractive_fallback' or 'bedrock'"
  type        = string
  default     = "extractive_fallback"
  validation {
    condition     = contains(["extractive_fallback", "bedrock"], var.llm_provider)
    error_message = "Set llm_provider to extractive_fallback or bedrock."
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
