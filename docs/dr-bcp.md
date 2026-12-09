# Disaster recovery and business continuity

Design level, as the brief asks. The Azure side is fully coded (`terraform/modules/azure-dr`, `ansible/inventories/dr`, `gitops/clusters/dr`); the failover itself is a runbook, not automation.

## Assumptions about acceptable loss

* The digital channel can be unavailable for **up to 1 hour** in a true site disaster (declared, not a single component failure), and must lose **no more than 5 minutes** of acknowledged transactions. Inside DC1, component failures must lose **zero** data.
* Payments that were accepted but not yet settled are reconciled after failover with the core banking system. Idempotency keys stop client retries from creating duplicates.
* The core banking system and payment switches have their own DR. This platform needs connectivity to them from Azure (assumed provided over the same ExpressRoute or VPN).

## RTO / RPO by scenario

| Scenario | Detection | Recovery | RTO | RPO |
|---|---|---|---|---|
| Pod / node failure | probes, kubelet | reschedule, HPA | seconds | 0 |
| Rack / ESXi host loss | vSphere HA, k8s | vSphere HA restarts VMs, pods spread over racks | < 1 min (degraded) | 0 |
| PostgreSQL leader failure | Patroni (ttl 30 s) | automatic failover to sync standby, HAProxy follows | ≤ 40 s for writes | **0** (sync) |
| Both PG replicas lost | Patroni | leader keeps serving (non-strict sync); rebuild replicas from pgBackRest | 0 | 0 (reduced redundancy, paged) |
| Vault node loss | Raft | leader election | 0 | 0 |
| Kubernetes cluster unrecoverable | monitoring | rebuild with Ansible + Argo CD from Git, DB untouched | ~2 h (or fail over to DR) | 0 |
| Bad release | canary analysis | automatic rollback | minutes | 0 |
| Logical corruption / ransomware | app checks, alerts | pgBackRest PITR from immutable repo2 to a point before the event | ≤ 4 h | to the chosen point |
| **Full DC1 loss** | multi-signal, human declaration | **failover to Azure** (runbook) | **≤ 1 h** | **≤ 5 min** (typically seconds) |

## Backup and replication

| Data | Mechanism | Frequency | Retention | Where |
|---|---|---|---|---|
| PostgreSQL (live) | Streaming to Patroni standby cluster in Azure (async, replication slot `dr_standby`) | continuous | n/a | Azure VMs |
| PostgreSQL (backup) | pgBackRest full weekly, diff daily, WAL archive continuous (`archive_timeout=60s`), encrypted AES-256, `verify` after each run | continuous / daily | repo1: 5 full; repo2: 8 full | repo1 on-prem S3; **repo2 Azure Blob, immutable (WORM 35 d)** |
| Vault | Raft snapshot from the active node | every 15 min | 2 days local, 35 days in Blob (immutable) | DC1 + Azure Blob |
| Container images | Harbor → ACR replication (signed images + signatures + SBOMs) | on push | per retention policy | ACR |
| Kubernetes desired state | Git (Argo CD) | every commit | Git history | GitLab (+ GitLab Geo/backup, assumed) |
| Kubernetes runtime state / PVs | Velero (Kopia FS backup) | daily | 30 days | on-prem S3, replicated to Blob |
| Terraform state | GitLab-managed state (versioned) | every apply | versions kept | GitLab |

Backups are only real once they've been restored. A monthly CI job restores the latest pgBackRest backup to a scratch VM and runs consistency checks. A quarterly DR drill does a full failover.

## DR site sizing (warm standby)

| Component | Idle | During DR |
|---|---|---|
| AKS system pool | 3 × D4ds_v5 | 3–5 (autoscale) |
| accounts / payments pools | 1 node each | 3–6 each (autoscale + HPA min raised) |
| Patroni standby | 3 × E8ds_v5, replaying WAL | promoted; sync replication re-enabled |
| App Gateway WAF_v2 | deployed, no traffic | receives traffic from GSLB |
| Prometheus | 1 replica | 2 replicas |

## Failover process (summary)

Full steps are in [runbooks/dr-failover.md](runbooks/dr-failover.md). Failover is **manual and declared**. Automatic cross-site failover risks split-brain (two primaries accepting payments), which is far worse for a bank than an extra 15 minutes of downtime.

1. **Declare.** The incident commander confirms DC1 is lost or won't be back within the RTO. The decision and its time are recorded.
2. **Fence DC1.** Make sure the old primary can't accept writes even if it comes back: block the DC1 HAProxy VIP at the firewall, and tear down the replication link from Azure's side.
3. **Promote the database.** Remove `standby_cluster` from the Patroni DCS config with `patronictl edit-config`. The Azure cluster elects a leader; the ILB `/primary` probe now passes. Re-enable `synchronous_mode` in Azure.
4. **Vault.** If the on-prem Vault is gone, restore the latest Raft snapshot into the DR Vault (auto-unseals with the same Key Vault key). Re-point the DR cluster's ESO and cert-manager.
5. **Scale up.** Raise the AKS node pool minimums, HPA minimums (`values-dr.yaml`) and Prometheus replicas. Argo CD is already running the same versions as prod: same digests, replicated to ACR.
6. **Switch traffic.** GSLB/DNS points `api.bank.example` and `www.bank.example` at the Azure App Gateway WAF (TTL 60 s). The SPA is served from Blob static hosting behind the App Gateway; it's a copy of the same build artifact.
7. **Verify.** Synthetic transactions, SLO dashboards, reconciliation with core banking.
8. **Communicate.** Status page, regulator notification per incident policy.

Expected timeline: decision 15 min, fence and promote 10 min, scale and verify 20 min, DNS propagation ≤ 5 min. That's about **50 minutes**, inside the 1-hour RTO.

## Failback

Failback is a planned change, not an emergency:

1. Rebuild DC1 from code (Terraform, Ansible, Argo CD).
2. Re-seed the DC1 Patroni cluster as a *standby* of Azure (pgBackRest restore, then streaming).
3. In a maintenance window: stop writes, confirm zero lag, promote DC1, demote Azure back to standby, switch the GSLB.
4. Re-establish DC1 → Azure replication.

## Testing

| Test | Frequency | Scope |
|---|---|---|
| pgBackRest restore test | monthly (automated) | restore + checksums + row counts |
| Vault snapshot restore | quarterly | restore into an isolated Vault |
| Component failover (Patroni, rack, Vault) | quarterly game day | staging, then prod in a window |
| Full DR failover drill | twice a year | prod, planned, with business sign-off; measures actual RTO/RPO |
