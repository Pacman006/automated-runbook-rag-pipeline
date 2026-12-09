# Runbook RAG pipeline operations

## Local reproduction

Run `make test`, `make local-demo`, and `make drill` from the repository root. The drill times recovery from a corrupt index through successful retrieval across the four runbooks.

## Production rollout

1. Choose the deployment account and Region. Confirm the AWS caller identity and set a distinct project name and `environment = "production"`. Check for the account's GitHub OIDC provider before deciding whether Terraform should create it.
2. Initialize a separate state backend before the first persistent apply. With S3, use a private, versioned bucket dedicated to state, an environment-specific key, encryption, and `use_lockfile = true` with a Terraform version that supports it. Grant access to the deployment operators. [Terraform S3 backend](https://developer.hashicorp.com/terraform/language/backend/s3)
3. Review a saved Terraform plan. For the first rollout, check for a create-only plan, versioning enabled, `force_destroy = false` on the runbooks bucket, and `AWS_IAM` on `POST /ask`.
4. Apply the approved plan and [connect the GitHub sync workflow](../README.md#connect-a-deployed-stack-to-github). Check that the workflow used OIDC, then verify the expected runbook keys, index, and four signed API queries.
5. For an application rollback, plan and apply the last known-good Terraform revision against the same production state and revert the affected runbook commits on `main` so GitHub sync restores them. For retirement, decide how to retain the runbooks and their versions before applying a destroy plan. S3 rejects deletion of a nonempty production bucket.

## Stale or unavailable search

1. Confirm the latest GitHub Actions run reached the S3 sync steps and the target bucket contains the expected Markdown under `runbooks/`.
2. Inspect the ingest and query Lambda log groups and error alarms in the deployment region. Confirm the notification covers both object creation and removal.
3. Restore malformed or empty documents in Git and rerun the workflow. To trigger a rebuild after a corrupt index has been identified, upload a known-good runbook again. A plain S3 sync can skip unchanged files.
4. Confirm `index/runbook_chunks.json` holds the expected document keys. Send an authenticated test request to `POST /ask` and check the file and section citations.

## Regional recovery drill

Record the approved fallback account and Region, the maximum acceptable search outage (RTO), and the maximum acceptable loss of committed runbook changes (RPO). Check that the recovery identity can access Lambda and API Gateway there. An enabled Region can still be subject to AWS Organizations restrictions. [AWS recovery objectives](https://docs.aws.amazon.com/wellarchitected/latest/framework/rel13-bp01.html)

1. Record the latest intended runbook commit at the simulated outage and start the clock. From a fresh checkout, fetch the pinned release and the intended runbook revision from Git. Record the time when the checkout is ready.
2. Use a unique project name, isolated Terraform state, and an explicit fallback Region. Check the caller account before planning and review a create-only plan. Apply it and record the time when deployment finishes.
3. Sync the intended Markdown into the new bucket's `runbooks/` prefix. Compare the destination Markdown files against the expected Git revision to catch missing files, changed content, and unexpected files. Wait for the index to contain the expected document keys and record when it is ready.
4. Point an isolated test client at Terraform's `ask_endpoint_url`. Use Signature Version 4 configured for the fallback Region and an identity with `execute-api:Invoke` on the new API's `POST /ask` route. Stop the clock when all four queries in `scripts/local_rag_test.py` return HTTP 200 and cite the expected runbook and a section.
5. Record the total outage-to-query time, each milestone, the expected and recovered Git revisions, and any runbook changes missing after recovery. Restore the test client's settings. Review the destroy plan against the isolated state, then verify that the temporary resources are gone.

Compare the measured outage and missing changes with both targets. Keep Git restore if it meets both. If waiting for source files or restoring them is the bottleneck, evaluate whether S3 replication would meet the target and set the destination and retention policy. If deploying the API or switching clients consumes most of the outage, use those timings to assess keeping a fallback API ready. [S3 replication](https://docs.aws.amazon.com/AmazonS3/latest/userguide/replication.html)

## Investigate failed requests or ingestion

- For a query failure, check the `<project-name>-api-5xx` alarm. It evaluates the HTTP API's `5xx` metric every minute. Look up the API Gateway request ID in `/aws/apigateway/<project-name>` and use the Lambda logs and sampled traces to investigate integration failures. [HTTP API CloudWatch metrics](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-metrics.html)
- For exhausted ingest retries, inspect `<project-name>-ingest-failures` in Amazon SQS. Match the message's `RequestID` and error attributes to the ingest Lambda logs. After fixing the cause, re-upload the affected runbook to trigger ingestion from the current S3 object. Failed events expire after 14 days.

## Send API error alerts to on-call

Set `api_5xx_alarm_topic_arn` to an existing SNS topic in the stack's Region. Use a topic with a confirmed on-call subscription. The alarm publishes when it enters `ALARM`. With the setting omitted, observe the alarm in CloudWatch. [CloudWatch alarm notifications](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/Notify_Users_Alarm_Changes.html)

```hcl
api_5xx_alarm_topic_arn = "arn:aws:sns:ap-southeast-2:123456789012:runbook-alerts"
```

Ask the topic owner to merge this statement into the topic's existing access policy. Replace the sample alarm and topic ARNs and use the alarm owner's account ID for `aws:SourceAccount`.

```json
{
  "Sid": "AllowRunbookApiAlarmPublish",
  "Effect": "Allow",
  "Principal": {"Service": "cloudwatch.amazonaws.com"},
  "Action": "sns:Publish",
  "Resource": "arn:aws:sns:ap-southeast-2:123456789012:runbook-alerts",
  "Condition": {
    "ArnEquals": {
      "aws:SourceArn": "arn:aws:cloudwatch:ap-southeast-2:123456789012:alarm:runbook-rag-pipeline-api-5xx"
    },
    "StringEquals": {"aws:SourceAccount": "123456789012"}
  }
}
```

For an encrypted topic, use a customer-managed KMS key whose policy allows the CloudWatch service principal to call `kms:GenerateDataKey*` and `kms:Decrypt`. [Encrypted SNS topics for CloudWatch alarms](https://repost.aws/knowledge-center/cloudwatch-configure-alarm-sns)

For delivery verification, use a test stack and an approved test subscriber. Trigger one controlled `5xx`, check the alarm history for a successful SNS action, and confirm the subscriber received the matching alarm name and state. Restore a healthy query after the test. [SNS notification troubleshooting](https://repost.aws/knowledge-center/cloudwatch-receive-sns-for-alarm-trigger)

## S3 server access logging

Set `s3_access_log_bucket_name` in `terraform/terraform.tfvars` to use an existing, separate general-purpose bucket in the same account and Region. Use SSE-S3 on the destination and keep Object Lock and Requester Pays disabled there. The destination bucket owner manages its access controls, lifecycle, and retention. [S3 log destination requirements](https://docs.aws.amazon.com/AmazonS3/latest/userguide/enable-server-access-logging.html)

```hcl
s3_access_log_bucket_name = "example-s3-access-logs"
```

Merge this statement into the **destination** bucket policy. Replace the sample bucket, project name, and account ID. If the source already exists, use its exact ARN in `aws:SourceArn`. [S3 log delivery permissions](https://docs.aws.amazon.com/AmazonS3/latest/userguide/enable-server-access-logging.html#enable-logging-bucket-policy)

```json
{
  "Sid": "AllowPipelineS3AccessLogs",
  "Effect": "Allow",
  "Principal": {"Service": "logging.s3.amazonaws.com"},
  "Action": "s3:PutObject",
  "Resource": "arn:aws:s3:::example-s3-access-logs/s3-access/runbook-rag-pipeline/*",
  "Condition": {
    "ArnLike": {
      "aws:SourceArn": "arn:aws:s3:::runbook-rag-pipeline-*"
    },
    "StringEquals": {
      "aws:SourceAccount": "123456789012"
    }
  }
}
```

In an enabled deployment, verify the target bucket and prefix with `aws s3api get-bucket-logging --bucket <runbooks-bucket>`. Log keys include the source account, Region, bucket, and event date under `s3-access/<project-name>/`. Delivery is best effort. The default Terraform plan omits the logging resource when the destination is unset. [S3 server access log delivery](https://docs.aws.amazon.com/AmazonS3/latest/userguide/ServerLogs.html)

## Lambda reserved concurrency

Set `lambda_reserved_concurrency` in `terraform/terraform.tfvars` to reserve and cap concurrency for either function. An omitted function uses the account's shared pool. Choose limits that fit the deployment Region's current unreserved capacity. AWS requires at least 100 executions to remain unreserved when making a reservation. Accounts with a 10-execution quota use the shared pool. [Lambda reserved concurrency](https://docs.aws.amazon.com/lambda/latest/dg/configuration-concurrency.html)

```hcl
lambda_reserved_concurrency = {
  ingest = 2
  query  = 4
}
```

Check available capacity with `aws lambda get-account-settings --region <region> --query AccountLimit.UnreservedConcurrentExecutions`. An ingest cap can cause asynchronous retries during a burst. Watch the ingest function's `Throttles` metric and dead-letter queue. The query cap can lead to failed requests at the API when Lambda throttles.

Review the evaluated Terraform plan to confirm each reservation. A plan value of `-1` means the function uses shared concurrency. The static Checkov report recognizes the configurable argument in either mode.

## Lambda code signing

Set `lambda_code_signing` in `terraform/terraform.tfvars` to deploy the two functions using signed artifacts. Prepare a separate ZIP for each function with its `handler.py` at the archive root. Use AWS Signer with the `AWSLambda-SHA384-ECDSA` platform, then download the two signed ZIPs into the Terraform working directory. Keep the signed files intact after downloading. [AWS Signer workflow for Lambda](https://docs.aws.amazon.com/lambda/latest/dg/governance-code-signing.html)

Use a Lambda code signing configuration in the deployment Region that trusts the signing profile version and uses `Enforce`. The Terraform identity needs permission to read the configuration and associate it with the functions. Terraform checks the policy and hashes the signed ZIPs as supplied. Lambda validates the signatures when the code is deployed. [Lambda code signing policies](https://docs.aws.amazon.com/lambda/latest/dg/configuration-codesigning.html)

```hcl
lambda_code_signing = {
  config_arn      = "arn:aws:lambda:ap-south-1:123456789012:code-signing-config:csc-0123456789abcdef0"
  ingest_zip_path = "ingest-signed.zip"
  query_zip_path  = "query-signed.zip"
}
```

Keep signed ZIPs available for both Terraform planning and deployment. With `lambda_code_signing` unset, Terraform packages the repository's source files locally. Review the evaluated plan to confirm which mode is active. The static Checkov report can recognize the optional association in the Terraform source.

## Lambda VPC attachment

Set `lambda_vpc` in `terraform/terraform.tfvars` to attach both functions to existing private subnets and security groups in the same VPC and Region. The Terraform identity needs the EC2 permissions Lambda uses to verify the VPC resources. The functions' execution roles let the Lambda service manage Hyperplane network interfaces. A scoped deny prevents function code from making the corresponding EC2 calls. [Lambda VPC permissions](https://docs.aws.amazon.com/lambda/latest/dg/configuration-vpc.html)

```hcl
lambda_vpc = {
  subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
  security_group_ids = ["sg-0123456789abcdef0"]
}
```

From every selected subnet, allow HTTPS to the same-Region S3 endpoint. A gateway endpoint can provide the route without NAT. For `llm_provider = "bedrock"`, also provide access to the Bedrock Runtime endpoint. If you use an interface endpoint for Bedrock, enable private DNS and allow HTTPS between the function and endpoint security groups. The network owner manages these prerequisites. [S3 gateway endpoints](https://docs.aws.amazon.com/vpc/latest/privatelink/vpc-endpoints-s3.html), [Bedrock interface endpoints](https://docs.aws.amazon.com/bedrock/latest/userguide/vpc-interface-endpoints.html)

Before removing the VPC option or tearing down an attached deployment, set `attach = false` within the existing `lambda_vpc` object and apply that detach first. This keeps the execution-role permissions required for network interface cleanup. After Lambda releases the interfaces it no longer needs, remove the object or proceed with teardown. Lambda can take up to 20 minutes to release an unused interface and retains interfaces used by other functions or published versions. [Hyperplane network interface lifecycle](https://docs.aws.amazon.com/lambda/latest/dg/configuration-vpc.html#configuration-vpc-enis)

An unset `lambda_vpc` uses Lambda-managed networking. Check the evaluated plan to confirm attachment. The static Checkov report may count the optional VPC block even when it is inactive.
