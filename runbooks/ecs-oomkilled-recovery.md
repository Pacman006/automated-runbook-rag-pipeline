# Runbook: ECS Fargate Task Exit Code 137 (OOMKilled)

## Symptoms
- ECS service events log: `OutOfMemoryError: Container killed due to memory usage`.
- Container stops with exit code `137` during large CSV export requests (`/orders/export`).

## Diagnostic Steps
1. Check CloudWatch Container Insights `MemoryUtilized` vs `MemoryReserved`.
2. Identify blocking or memory-heavy endpoints by correlating ALB access logs with task restart timestamps.

## Remediation
1. **Immediate mitigation:** Increase ECS task definition memory limit (e.g., from `512 MiB` to `1024 MiB`) and redeploy.
2. **Architectural fix (Strangler Fig):** Offload memory-intensive batch endpoints (`/orders/export`) from synchronous API containers to **AWS Lambda + Amazon SQS** asynchronous workers so checkout latency stays isolated.
