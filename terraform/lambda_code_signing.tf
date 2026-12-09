locals {
  use_signed_lambda_packages = var.lambda_code_signing != null
  lambda_code_signing_arn    = one(data.aws_lambda_code_signing_config.pipeline[*].arn)
}

data "aws_lambda_code_signing_config" "pipeline" {
  count = local.use_signed_lambda_packages ? 1 : 0
  arn   = var.lambda_code_signing.config_arn

  lifecycle {
    postcondition {
      condition     = try(one(self.policies).untrusted_artifact_on_deployment == "Enforce", false)
      error_message = "The Lambda code signing configuration must enforce signature validation."
    }
  }
}
