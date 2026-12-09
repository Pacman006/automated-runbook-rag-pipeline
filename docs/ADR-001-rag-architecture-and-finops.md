# ADR 001 — Runbook retrieval and cost controls

Status: Accepted for the demonstration project.

Store the token-frequency index in the same private, versioned S3 bucket as the runbooks. Use a heading-aware chunker and cosine similarity for citation retrieval. The default answer quotes the highest-ranked section and the API returns section citations.

The offline harness and CI use no AWS resources. Live requests can incur AWS charges. Keep `llm_provider = "extractive_fallback"` for the default deployment. Optional Bedrock runtime mode adds model calls. Keep `enable_bedrock_kb = false` so Terraform omits the Knowledge Base IAM scaffolding. Managed Knowledge Base and vector storage provisioning are outside the current Terraform configuration.

GitHub Actions uses short-lived IAM OIDC credentials scoped to the repository's `main` ref. The sync role can change objects only under `runbooks/`. The index is written by the ingest Lambda and read by the query Lambda.

The ingest Lambda uses an S3 conditional write against the index ETag. If another invocation changes the index between the read and the write, ingestion reloads the new index and reapplies the notification. This lets the function share the account's Lambda concurrency pool while preserving concurrent index updates.

## Checkov review

The stack configures API Gateway access logs and Lambda tracing. CloudWatch retains all three log groups for 365 days. S3 expires noncurrent versions under `index/` after 30 days and aborts incomplete multipart uploads after 7 days. A TLS-only, SQS-encrypted dead-letter queue retains failed asynchronous ingest events for 14 days.

The first hardening pass reduced the static Checkov report from 21 to 15 findings. CI now runs mocked Terraform plans alongside Checkov to verify which controls the default and opt-in configurations actually enable.

| Reviewed check | Count | Decision |
| --- | ---: | --- |
| `CKV_AWS_115` | 2 | Both functions share the regional concurrency pool by default, including in accounts with a 10-execution quota. Deployments with enough capacity can set [reserved concurrency](RUNBOOK-rag-pipeline-ops.md#lambda-reserved-concurrency). Conditional S3 writes protect the index. |
| `CKV_AWS_116` | 1 | API Gateway invokes the query function synchronously. The API Gateway `5xx` alarm monitors errors returned to callers. The ingest dead-letter queue handles asynchronous S3 notifications. |
| `CKV_AWS_117` | 2 | Deployments with approved subnets and service egress can opt in to [Lambda VPC attachment](RUNBOOK-rag-pipeline-ops.md#lambda-vpc-attachment). Lambda-managed networking remains the default. |
| `CKV_AWS_144` | 1 | Git holds the source runbooks, and ingestion can rebuild the index. Use the [recovery drill](RCA-001-ingestion-incident-drill.md) to measure the rebuild path. A replication decision needs recovery time and data-loss targets, an approved destination Region, and a retention policy. |
| `CKV_AWS_145`, `CKV_AWS_158`, `CKV_AWS_173` | 6 | The default configuration uses service encryption. Deployments that require a customer-managed key can use the [KMS option](CUSTOMER-MANAGED-ENCRYPTION.md). |
| `CKV_AWS_18` | 1 | Deployments with a separate log destination can enable [S3 server access logging](RUNBOOK-rag-pipeline-ops.md#s3-server-access-logging). |
| `CKV_AWS_272` | 2 | Deployments with signed packages can opt in to [Lambda code signing](RUNBOOK-rag-pipeline-ops.md#lambda-code-signing). Local packaging remains the default. |
| `CKV_AWS_290`, `CKV_AWS_355` | 2 | Retain the six EC2 permissions with wildcard resource scope required by Lambda for Hyperplane network interface management. An explicit deny tied to the originating function ARN blocks those calls from function code. CI checks both statements and verifies that a detach plan keeps the policies for cleanup. [Lambda VPC permissions](https://docs.aws.amazon.com/lambda/latest/dg/configuration-vpc.html#configuration-vpc-permissions) |
