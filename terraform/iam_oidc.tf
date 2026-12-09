# ==============================================================================
# Keyless GitHub Actions Authentication via AWS IAM OIDC (Zero Static Access Keys)
# ==============================================================================

data "aws_caller_identity" "current" {}

resource "aws_iam_openid_connect_provider" "github" {
  count           = var.create_github_oidc_provider ? 1 : 0
  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1", "1c58a3a8518e8759bf075b76b750d4f2df264fcd"]
}

locals {
  oidc_provider_arn   = var.create_github_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : "arn:aws:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/token.actions.githubusercontent.com"
  oidc_subject_prefix = coalesce(var.github_oidc_subject_prefix, "repo:${var.github_repository}")
}

# The sync workflow assumes the role from the repository's main branch.
resource "aws_iam_role" "github_actions_rag" {
  name = "${var.project_name}-gha-oidc-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Federated = local.oidc_provider_arn
      }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = "${local.oidc_subject_prefix}:ref:refs/heads/main"
        }
      }
    }]
  })
}

# Scoped exclusively to syncing runbooks to the RAG S3 bucket
resource "aws_iam_role_policy" "gha_s3_sync" {
  name = "${var.project_name}-gha-s3-sync"
  role = aws_iam_role.github_actions_rag.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = ["s3:ListBucket"]
        Resource  = aws_s3_bucket.runbooks.arn
        Condition = { StringLike = { "s3:prefix" = ["runbooks/", "runbooks/*"] } }
      },
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"]
        Resource = "${aws_s3_bucket.runbooks.arn}/runbooks/*"
      }
    ]
  })
}
