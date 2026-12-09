# ADR 001 — Runbook retrieval and cost controls

Status: Accepted for the demonstration project.

Store the token-frequency index in the same private, versioned S3 bucket as the runbooks. Use a heading-aware chunker and cosine similarity for citation retrieval. The default answer quotes the highest-ranked section and the API returns section citations.

The offline harness and CI use no AWS resources. Live requests can incur AWS charges. Keep `llm_provider = "extractive_fallback"` for the default deployment. Optional Bedrock runtime mode adds model calls. Keep `enable_bedrock_kb = false` so Terraform omits the Knowledge Base IAM scaffolding. Managed Knowledge Base and vector storage provisioning are outside the current Terraform configuration.

GitHub Actions uses short-lived IAM OIDC credentials scoped to the repository's `main` ref. The sync role can change objects only under `runbooks/`. The index is written by the ingest Lambda and read by the query Lambda.

The ingest Lambda uses an S3 conditional write against the index ETag. If another invocation changes the index between the read and the write, ingestion reloads the new index and reapplies the notification. This lets the function share the account's Lambda concurrency pool while preserving concurrent index updates.
