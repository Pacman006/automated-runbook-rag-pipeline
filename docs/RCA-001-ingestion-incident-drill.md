# RCA 001 — Corrupt index and malformed runbook

The local drill writes truncated JSON to the index and introduces a Markdown object with invalid UTF-8. It sends a runbook notification through the ingestion handler using an in-memory S3 client.

The handler detects the unreadable document map, enumerates runbooks from S3 and rebuilds the index. It skips the malformed file and verifies that all four valid runbooks can be retrieved. It also exercises a heading-only document, a deletion and replay of an older creation notification.

Run `make drill` for two measurements. The empty-index rebuild starts by reading all four runbooks from the local checkout into the S3 mock. The corrupt-index recovery starts with the simulated notification. Both measurements end after all four retrieval checks pass.

On December 9, 2026, ten local trials started by extracting `runbooks/` from Git commit `7960cb4` with `git archive`. They ended after rebuilding the index from scratch and verifying all four queries. The median was 57 ms, with a range of 54–94 ms.

## Sydney live drill

On December 9, 2026, Terraform applied commit `a744fdd` in `ap-southeast-2` in 87 seconds. Starting with the runbooks already checked out and the test bucket empty, S3 sync finished at 2.81 seconds. The complete index, containing four runbooks and 12 chunks, was observed at 8.84 seconds. All four signed API queries returned the expected citations by 14.42 seconds.

The test API returned HTTP 500 while its index was temporarily invalid, and API Gateway logged the matching request ID. Restoring the index returned the API to HTTP 200. CloudWatch transitioned from `OK` to `ALARM` and back to `OK`. Terraform teardown removed all 31 temporary resources.

The measurements cover a single run with a local checkout and direct S3 sync. Run the [regional recovery drill](RUNBOOK-rag-pipeline-ops.md#regional-recovery-drill) to include Git fetch, deployment in the fallback Region, and switching a test client.
