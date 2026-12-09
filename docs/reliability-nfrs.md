# Reliability and NFRs

## Targets

| NFR | Target | How it's measured |
|---|---|---|
| Availability (API) | 99.9% monthly (≤ 43.8 min downtime) | non-5xx ratio at the ingress, SLO recording rules per service |
| Latency | p99 < 300 ms accounts, < 600 ms payments | `http_request_duration_seconds` histogram |
| Durability inside DC1 | no acknowledged transaction lost on node or rack failure | Patroni synchronous replication |
| DR | RPO ≤ 5 min, RTO ≤ 1 h (site loss) | see [dr-bcp.md](dr-bcp.md) |

## Why 99.9% is realistic: no single points of failure

Every tier has at least N+1 redundancy, spread over three racks:

| Tier | Redundancy | Failure handling | Customer impact of losing one |
|---|---|---|---|
| Edge (F5 WAF) | active/standby pair | F5 HA failover | sub-second |
| SPA web | 2 VMs + keepalived VIP (VRRP 1s adverts) | VIP moves | ~3 s |
| Ingress | 3 pods on 3 system nodes, BGP ECMP + BFD | route withdrawn in ~0.9 s | in-flight requests on that node |
| Kubernetes API | 3 control-plane nodes, kube-vip VIP | lease takeover ~5 s | none for running workloads |
| accounts / payments | ≥ 3 replicas, 1 per rack, HPA to 12, PDB | readiness + reschedule | none (capacity shrinks briefly) |
| PostgreSQL | Patroni x3, sync standby | automatic failover ≤ 30–40 s (ttl 30) | writes fail for ~30 s, no data loss |
| DB load balancer | HAProxy x2 + keepalived | VIP moves | ~3 s |
| Vault | 3 Raft voters | leader election | none (ESO retries; credentials last 24 h) |
| Racks | 3 | all of the above | degraded capacity, still serving |

**Budget check.** Failover events that cost about 30 seconds each (a DB failover) leave plenty of room in a 43-minute monthly budget. The real budget-eaters are bad releases and bad changes, which is why the release process gets the most automation: canary with automated analysis, PDBs, staged promotion and sync windows.

## Planned maintenance without downtime

* **OS patching** (`ansible/playbooks/patch.yml`): one node at a time per tier. Vault steps down, Patroni switches over, Kubernetes nodes drain under PDBs, and the HAProxy and SPA VIPs move.
* **App releases:** canary, `maxUnavailable: 0`, readiness gating, preStop sleep plus graceful drain.
* **Kubernetes upgrades:** kubeadm, control plane first and then each pool, the same drain/uncordon loop. Versions stay N-1 so AKS in DR can match.
* **Database minor upgrades:** replicas first, then switchover, then the old leader. Major upgrades are a planned change using `pg_upgrade` on a standby cluster.

## Low latency

* Ingress and the services sit in one L2/L3 zone, and `trafficDistribution: PreferClose` keeps service-to-service calls in the same rack when possible.
* Keepalive connection pools (ingress → upstreams 32 per worker; NGINX ↔ F5).
* **No CPU limits** on latency-sensitive pods: requests guarantee the share and the pools are dedicated, so CFS throttling never shows up as p99 spikes. Memory limits stay in place.
* Ingress caching for public reference data, and `proxy_cache_lock` stops thundering herds.
* Postgres: replicas serve reads through `:5001`, and `hot_standby_feedback` avoids query cancellations. Synchronous commit within one DC adds sub-millisecond latency per commit, which is acceptable for the durability gained.
* BFD for sub-second failure detection on the ingress VIP.

## Capacity and scaling

* **HPA** on CPU (65%) and memory (80%). It scales up fast (doubles every 30 seconds) and down slowly (one pod a minute after a 5-minute window).
* **Headroom alert:** `NodePoolCapacityLow` opens a ticket when a pool has less than 2 CPUs of unrequested capacity, because on-prem nodes can't appear in minutes the way cloud nodes do. A new node is a Terraform count change plus an Ansible run (about 15 minutes).
* **Quotas per namespace** stop one service from consuming the shared system pool or the database's connection limit (`max_connections` 400, split per role through Vault role settings).

## Failure-mode testing

These are planned game days in staging, then in prod during a maintenance window:

1. Power off a rack's hosts. Expect pods rescheduled, a Patroni failover if the leader was there, and the SLO alert *not* firing.
2. Kill the Patroni leader process. Expect a new leader within 40 seconds and HAProxy following it.
3. Break a release on purpose (return 500s on 5% of requests). Expect the canary analysis to fail and the Rollout to abort and roll back.
4. Seal one Vault node, then all of them. Expect apps unaffected for the 24-hour credential lifetime and the `VaultSealed` page to fire.
5. Full DR failover drill: see [runbooks/dr-failover.md](runbooks/dr-failover.md).
