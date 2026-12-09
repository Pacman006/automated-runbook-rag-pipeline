# Runbook: ALB Returning HTTP 502 Bad Gateway After Deployment

## Symptoms
- Clients receive `502 Bad Gateway` from the Application Load Balancer.
- CloudWatch metric `HTTPCode_ELB_502_Count` spikes immediately following a cutover or ECS task rollout.

## Diagnostic Steps
1. Inspect ALB Target Group health (`aws elbv2 describe-target-health --target-group-arn <ARN>`).
2. Check if backend keep-alive timeout (`uvicorn --timeout-keep-alive`) is shorter than ALB idle timeout (default 60s).
3. Inspect container logs in CloudWatch Logs for unhandled exceptions or missing environment variables (`DB_HOST`, `DB_PASSWORD`).

## Remediation
1. Set application HTTP keep-alive timeout to `65s` (greater than ALB's `60s` idle timeout) to prevent race-condition connection resets.
2. If triggered during a migration cutover, execute immediate listener rollback to the legacy target group (`RTO < 30s`).
3. Verify Security Group ingress on compute tier allows target port `8000` exclusively from the ALB Security Group ID.
