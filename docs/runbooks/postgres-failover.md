# Runbook: PostgreSQL / Patroni

Patroni fails over automatically. This runbook is for checking that it did, and for the planned operations.

## Alert: `PatroniNoLeader`

1. `sudo -u postgres patronictl -c /etc/patroni/config.yml list` on any PG node.
2. If etcd has lost quorum (2 of 3 down), Patroni demotes everything (no leader is the *safe* state).
   Restore etcd quorum first: `etcdctl endpoint health --cluster` with the TLS flags from `roles/patroni/tasks/etcd.yml`.
3. If a member is stuck: `patronictl restart <cluster> <member>`; if its data is broken, `patronictl reinit <cluster> <member>` (re-clones from the leader / pgBackRest).
4. Never start PostgreSQL by hand with `pg_ctl` on a Patroni node; that creates a second primary.

## Alert: `PatroniSyncStandbyMissing`

RPO inside the site is no longer zero. Find out why the replicas aren't streaming (`patronictl list`, `pg_stat_replication` on the leader); usually a replica is down or rebuilding. With `synchronous_mode_strict: false` writes continue; this is a *page* so someone restores redundancy quickly.

## Planned switchover (patching, host maintenance)

```bash
sudo -u postgres patronictl -c /etc/patroni/config.yml switchover --leader <current> --candidate <sync-standby> --force
```
HAProxy follows within ~4 s; apps see one reconnect. `playbooks/patch.yml` does this automatically.

## Point-in-time restore (logical corruption)

1. Stop writes (scale the affected service to 0 through Git, or block in HAProxy).
2. Restore to a **new** cluster, never over the live one:
   `pgbackrest --stanza=dbp-prod --type=time --target="2026-12-01 10:41:00+05:30" --repo=2 restore` on a scratch VM.
3. Validate with the business; then either repoint apps or copy back the affected data.
