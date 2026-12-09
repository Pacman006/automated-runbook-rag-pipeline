# Customer-managed KMS encryption

Set `customer_managed_kms_key_arn` in `terraform/terraform.tfvars` to opt in. Supply the full ARN of an existing, enabled symmetric encryption key in the deployment account and Region. Terraform looks up the key and checks its type and ownership. Manage the key and its rotation independently so the application stack and the key can be retired on different schedules.

```hcl
customer_managed_kms_key_arn = "arn:aws:kms:ap-south-1:123456789012:key/01234567-89ab-4def-8123-456789abcdef"
```

The option sets the S3 default encryption key, associates the key with both Lambda functions' server-side encryption and all three CloudWatch log groups, and adds scoped IAM permissions for the pipeline roles. S3 object ARNs are used as encryption context so the role policies can limit key use to the runbook and index prefixes.

Check the evaluated Terraform plan when reviewing encryption. The static Checkov report recognizes the optional attributes in the source. With the option unset, the plan keeps S3 on SSE-S3 and the Lambda and CloudWatch log groups on their service encryption defaults.

## Prepare the key policy

Enable IAM delegation for the key in the deployment account. Grant the Terraform deployment identity `kms:DescribeKey`, `kms:CreateGrant`, and `kms:Encrypt` for the key. Grant `kms:Decrypt` to the deployment identity if it reads or manages the encrypted Lambda environment variables. Keep log readers' access scoped to the key and the applicable CloudWatch Logs service. [KMS key policies](https://docs.aws.amazon.com/kms/latest/developerguide/key-policy-default.html), [Lambda environment encryption](https://docs.aws.amazon.com/lambda/latest/dg/configuration-envvars-encryption.html)

Add the following CloudWatch Logs statement to the existing key policy. Replace the sample Region, account ID, and project name with those of the deployment. The resource wildcard in a KMS key policy refers to the key that the policy is attached to. [CloudWatch Logs key policy](https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/encrypt-log-data-kms.html)

```json
{
  "Sid": "AllowPipelineCloudWatchLogs",
  "Effect": "Allow",
  "Principal": {"Service": "logs.ap-south-1.amazonaws.com"},
  "Action": [
    "kms:Encrypt",
    "kms:Decrypt",
    "kms:ReEncrypt*",
    "kms:GenerateDataKey*",
    "kms:DescribeKey"
  ],
  "Resource": "*",
  "Condition": {
    "ArnEquals": {
      "kms:EncryptionContext:aws:logs:arn": [
        "arn:aws:logs:ap-south-1:123456789012:log-group:/aws/lambda/runbook-rag-pipeline-ingest",
        "arn:aws:logs:ap-south-1:123456789012:log-group:/aws/lambda/runbook-rag-pipeline-query",
        "arn:aws:logs:ap-south-1:123456789012:log-group:/aws/apigateway/runbook-rag-pipeline"
      ]
    }
  }
}
```

## Retain access to previously encrypted data

Existing S3 object versions and log entries retain their original encryption. Before switching or removing the configured key ARN, rewrite active S3 objects with the intended encryption and preserve the old key and the required permissions for any object versions and logs you need to read. Terraform manages the application resources that use the key. The key owner controls deletion. [S3 encryption and key permissions](https://docs.aws.amazon.com/AmazonS3/latest/userguide/UsingKMSEncryption.html), [CloudWatch Logs key association](https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/encrypt-log-data-kms.html)
