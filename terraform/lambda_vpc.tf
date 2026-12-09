locals {
  lambda_vpc_config = [for config in var.lambda_vpc[*] : config if config.attach]
  lambda_eni_actions = [
    "ec2:CreateNetworkInterface",
    "ec2:DescribeNetworkInterfaces",
    "ec2:DescribeSubnets",
    "ec2:DeleteNetworkInterface",
    "ec2:AssignPrivateIpAddresses",
    "ec2:UnassignPrivateIpAddresses",
  ]
}

resource "aws_iam_role_policy" "lambda_vpc" {
  for_each = var.lambda_vpc == null ? {} : {
    ingest = aws_iam_role.ingest_lambda.name
    query  = aws_iam_role.query_lambda.name
  }

  name = "${var.project_name}-${each.key}-vpc"
  role = each.value
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "AllowLambdaToManageNetworkInterfaces"
        Effect   = "Allow"
        Action   = local.lambda_eni_actions
        Resource = "*"
      },
      {
        Sid      = "DenyNetworkInterfaceCallsFromFunctionCode"
        Effect   = "Deny"
        Action   = concat(local.lambda_eni_actions, ["ec2:DetachNetworkInterface"])
        Resource = "*"
        Condition = {
          ArnEquals = {
            "lambda:SourceFunctionArn" = "arn:aws:lambda:${var.aws_region}:${data.aws_caller_identity.current.account_id}:function:${var.project_name}-${each.key}"
          }
        }
      }
    ]
  })
}
