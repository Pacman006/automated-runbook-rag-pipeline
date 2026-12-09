# RCA 001 — Corrupt index and malformed runbook

The local drill writes truncated JSON to the index and introduces a Markdown object with invalid UTF-8. It sends a runbook notification through the ingestion handler using an in-memory S3 client.

The handler detects the unreadable document map, enumerates runbooks from S3 and rebuilds the index. It skips the malformed file and verifies that all four valid runbooks can be retrieved. It also exercises a heading-only document, a deletion and replay of an older creation notification.

Run `make drill` for the current recovery measurement. Its elapsed time includes the simulated notification and all four retrieval checks. Production timing additionally depends on notification delivery, Lambda runtime and S3 I/O.
