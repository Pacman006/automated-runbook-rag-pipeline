# Runbook: AWS Lambda Throttling (HTTP 429)

## Symptoms

Lambda invocations return HTTP 429 or `TooManyRequestsException`. The CloudWatch `Throttles` metric rises during a burst or while `ConcurrentExecutions` approaches the function's reserved concurrency.

## Diagnostic Steps

1. Compare CloudWatch `Throttles`, `ConcurrentExecutions`, `Duration`, and `Invocations` for the affected function and region.
2. Inspect the function's reserved concurrency and the regional account quota. For an event source, also check its concurrency setting and backlog.

## Remediation

1. Use capped exponential backoff with jitter for retryable synchronous invocations. Confirm callers can safely retry.
2. Reduce incoming concurrency or process queued work at a sustainable rate. Adjust reserved concurrency only after checking the downstream service's capacity.
3. Confirm the throttle count returns to its prior level and any event backlog drains.
