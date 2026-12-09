# Runbook: Amazon RDS PostgreSQL Logical Replication Lag

## Symptoms
- `pg_stat_subscription` shows growing byte delta between `received_lsn` and `latest_end_lsn`.
- Pre-cutover `verify_integrity.py` reports mismatched row counts or SHA-256 checksums.
- CloudWatch `OldestReplicationSlotLag` exceeds 100 MB on source PostgreSQL.

## Diagnostic Steps
1. Check active replication slots on source PostgreSQL:
   ```sql
   SELECT slot_name, active, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS lag
   FROM pg_replication_slots;
   ```
2. Verify target RDS parameter group has `rds.logical_replication = 1` applied (requires reboot after initial attach).
3. Check for long-running uncommitted transactions or missing primary keys on replicated tables.

## Remediation
1. Kill blocking idle-in-transaction sessions on target RDS if locks are stalling apply workers.
2. Increase `max_logical_replication_workers` if multiple publications share workers.
3. If lag exceeds 5 minutes before a scheduled cutover, **ABORT cutover** and defer until lag returns to `< 1 second`.
