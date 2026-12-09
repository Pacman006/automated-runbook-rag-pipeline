# RCA 001 — Corrupt index and malformed runbook

The local drill writes truncated JSON to the index and introduces a Markdown object with invalid UTF-8. It sends a runbook notification through the ingestion handler using an in-memory S3 client.

The handler detects the unreadable document map, enumerates runbooks from S3 and rebuilds the index. It skips the malformed file and verifies that all four valid runbooks can be retrieved. It also exercises a heading-only document, a deletion and replay of an older creation notification.

Run `make drill` for two measurements. The empty-index rebuild starts by reading all four runbooks from the local checkout into the S3 mock. The corrupt-index recovery starts with the simulated notification. Both measurements end after all four retrieval checks pass.

On December 9, 2026, ten local trials started by extracting `runbooks/` from Git commit `7960cb4` with `git archive`. They ended after rebuilding the index from scratch and verifying all four queries. The median was 57 ms, with a range of 54–94 ms. A live recovery drill still needs to measure checkout or download, S3 uploads, event delivery, Lambda execution, and the first successful API queries. Use that result and the required recovery objectives to decide whether cross-Region replication is needed.
