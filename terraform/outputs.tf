output "ask_endpoint_url" {
  description = "Live API Gateway endpoint for POST /ask"
  value       = "${aws_apigatewayv2_api.rag_api.api_endpoint}/ask"
}

output "runbooks_s3_bucket" {
  description = "S3 bucket where GitHub Actions syncs Markdown runbooks"
  value       = aws_s3_bucket.runbooks.id
}

output "deployment_region" {
  description = "AWS Region to use for GitHub Actions sync and API request signing"
  value       = var.aws_region
}

output "github_actions_oidc_role_arn" {
  description = "Configure this ARN as AWS_ROLE_ARN secret in GitHub Actions (no static keys!)"
  value       = aws_iam_role.github_actions_rag.arn
}
