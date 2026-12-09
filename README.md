# Automated Runbook RAG Pipeline

Keep on-call troubleshooting guidance searchable as runbooks change in Git. GitHub Actions validates code and Terraform. When AWS sync is configured, the workflow mirrors Markdown to S3 using GitHub OIDC. S3 notifications update a heading-aware index through the ingest Lambda. The query Lambda serves cited responses through API Gateway at `POST /ask`.

## Local validation

```bash
make test
make local-demo
make drill
(cd terraform && terraform fmt -check -recursive && terraform init -backend=false -lockfile=readonly && terraform validate)
make tf-test
```

Local Python checks use the standard library. Terraform verifies provider packages against the committed lockfile and validates the configuration without initializing a remote backend. Checkov runs in CI in reporting mode, so its findings remain available for review.

`make tf-test` uses Terraform 1.11 or later to evaluate the default and opt-in plans with mocked providers. The tests exercise the configuration without AWS credentials. CI runs them on each pull request alongside the static Checkov report.

## Cost and identity defaults

`llm_provider = "extractive_fallback"` serves cited runbook excerpts. `enable_bedrock_kb = false` keeps optional Knowledge Base IAM scaffolding disabled. The offline checks use no AWS resources. A live deployment can incur AWS charges.

S3, CloudWatch Logs, and Lambda use their service encryption defaults. To use an existing customer-managed key, see [Customer-managed KMS encryption](docs/CUSTOMER-MANAGED-ENCRYPTION.md).

To collect S3 bucket access logs in a separate bucket, see [S3 server access logging](docs/RUNBOOK-rag-pipeline-ops.md#s3-server-access-logging).

## Connect a deployed stack to GitHub

1. Set `github_repository` and `aws_region` in your deployment configuration. Set `create_github_oidc_provider = false` if the AWS account already has the GitHub OIDC provider. The sync role trusts the configured repository's `main` branch.

   If the repository uses immutable OIDC subjects, set `github_oidc_subject_prefix` to the value returned by `gh api repos/OWNER/REPO/actions/oidc/customization/sub --jq .sub_claim_prefix`. Terraform appends the branch condition.
2. From the repository root, after you separately deploy the Terraform stack, run:

   ```bash
   gh secret set AWS_ROLE_ARN --body "$(terraform -chdir=terraform output -raw github_actions_oidc_role_arn)"
   gh secret set RUNBOOKS_S3_BUCKET --body "$(terraform -chdir=terraform output -raw runbooks_s3_bucket)"
   gh variable set AWS_REGION --body ap-south-1
   gh workflow run rag-gitops-pipeline.yml --ref main
   ```

   Use the stack's region for `AWS_REGION`. When both repository secrets are unset, CI skips authentication and S3 sync. The sync step uses `--delete` to mirror the repository's Markdown under the bucket's `runbooks/` prefix.

3. To query the deployment, use AWS Signature Version 4 with an IAM principal granted `execute-api:Invoke` on `POST /ask`. Send a JSON body such as `{"question": "How do I diagnose ALB 502 errors?", "top_k": 3}`.

Run `make tf-destroy` when you are ready to tear down the stack. Review the interactive Terraform destroy plan before approving it. This stack is configured to remove its versioned S3 bucket and all objects during teardown.
