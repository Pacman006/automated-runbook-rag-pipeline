# Runbook RAG pipeline operations

## Local reproduction

Run `make test`, `make local-demo`, and `make drill` from the repository root. The drill times recovery from a corrupt index through successful retrieval across the four runbooks.

## Stale or unavailable search

1. Confirm the latest GitHub Actions run reached the S3 sync steps and the target bucket contains the expected Markdown under `runbooks/`.
2. Inspect the ingest and query Lambda log groups and error alarms in the deployment region. Confirm the notification covers both object creation and removal.
3. Restore malformed or empty documents in Git and rerun the workflow. To trigger a rebuild after a corrupt index has been identified, upload a known-good runbook again. A plain S3 sync can skip unchanged files.
4. Confirm `index/runbook_chunks.json` holds the expected document keys. Send an authenticated test request to `POST /ask` and check the file and section citations.
