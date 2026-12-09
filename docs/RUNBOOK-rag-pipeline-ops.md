# Runbook RAG pipeline operations

## Local reproduction

Run `make test`, `make local-demo`, and `make drill` from the repository root. The drill times recovery from a corrupt index through successful retrieval across the four runbooks.

## Stale or unavailable search

1. Confirm the latest GitHub Actions run reached the S3 sync steps and the target bucket contains the expected Markdown under `runbooks/`.
2. Inspect the ingest and query Lambda log groups and error alarms in the deployment region. Confirm the notification covers both object creation and removal.
3. Restore malformed or empty documents in Git and rerun the workflow. To trigger a rebuild after a corrupt index has been identified, upload a known-good runbook again. A plain S3 sync can skip unchanged files.
4. Confirm `index/runbook_chunks.json` holds the expected document keys. Send an authenticated test request to `POST /ask` and check the file and section citations.

## Investigate failed requests or ingestion

- For a query failure, look up the API Gateway request ID in `/aws/apigateway/<project-name>`. The access log includes the route, status, and latency. Use the query Lambda logs and sampled traces for integration failures.
- For exhausted ingest retries, inspect `<project-name>-ingest-failures` in Amazon SQS. Match the message's `RequestID` and error attributes to the ingest Lambda logs. After fixing the cause, re-upload the affected runbook to trigger ingestion from the current S3 object. Failed events expire after 14 days.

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
