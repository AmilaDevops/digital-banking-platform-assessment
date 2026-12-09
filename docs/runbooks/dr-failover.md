# Runbook: fail over to the Azure DR site

**When:** DC1 is lost, or won't be back within the 1 h RTO, and the incident commander (IC) has **declared a disaster**. Never run this for a single component failure; those self-heal inside DC1.

**Who:** IC + platform on-call + DBA on-call + network on-call. One person types, one person reads this runbook aloud and records times in the incident channel.

**Targets:** RTO ≤ 1 h from declaration, RPO ≤ 5 min.

## 0. Pre-checks (5 min)

- [ ] DR replication status before the outage (Grafana "DR replication", alert `PostgresDRStandbyLagging`). Note the last replayed LSN and its timestamp: that is the RPO you're accepting.
- [ ] VPN/ExpressRoute down or DC1 unreachable confirmed by network on-call.
- [ ] IC records the declaration time and the decision in the incident ticket.

## 1. Fence DC1 (5 min) - prevent split-brain

Even if DC1 comes back mid-procedure, it must not accept writes.

```bash
# from the Azure side: stop accepting replication / traffic from DC1
az network vpn-connection update -g rg-dbp-prod-dr -n cn-dbp-prod-dr-dc1 --set connectionMode=ResponderOnly
az network vpn-connection delete  -g rg-dbp-prod-dr -n cn-dbp-prod-dr-dc1   # if the tunnel is flapping
```
If any DC1 console access exists: shut down the DC1 HAProxy pair (`systemctl stop keepalived haproxy`) and block 10.10.30.10 on the internal firewall.

## 2. Promote the database (5-10 min)

```bash
ssh ansible@10.50.1.11
sudo -u postgres patronictl -c /etc/patroni/config.yml list          # all 3 members "Standby Leader"/"Replica"
sudo -u postgres patronictl -c /etc/patroni/config.yml edit-config \
     -s 'standby_cluster=null' -s 'synchronous_mode=true' --force
sudo -u postgres patronictl -c /etc/patroni/config.yml list          # one "Leader", replicas "Sync Standby"/"Replica"
psql "host=10.50.1.10 port=5432 sslmode=verify-full user=postgres" -c "select pg_is_in_recovery();"   # -> f
```
Record the promotion time and `pg_current_wal_lsn()`.

## 3. Vault (10 min, only if DC1 Vault is unreachable)

```bash
# restore latest snapshot into the DR Vault VM(s) (auto-unseals with the same Key Vault key)
azcopy copy "https://stdbpproddrbkp.blob.core.windows.net/vault-snapshots/<node>/raft-<latest>.snap" ./latest.snap
vault operator raft snapshot restore -force latest.snap
vault status        # Sealed: false, HA Mode: active
```
Update `vault.dbp.bank.local` in the DR private DNS zone to the DR Vault IP. ESO and cert-manager in AKS reconnect on their own.

## 4. Scale the DR cluster (5 min)

```bash
az aks nodepool update -g rg-dbp-prod-dr --cluster-name aks-dbp-prod-dr -n accounts --update-cluster-autoscaler --min-count 3 --max-count 6
az aks nodepool update -g rg-dbp-prod-dr --cluster-name aks-dbp-prod-dr -n payments --update-cluster-autoscaler --min-count 3 --max-count 6
```
Raise HPA minimums through Git (MR with `autoscaling.minReplicas: 3` in `gitops/apps/*/values-dr.yaml`, emergency change). Argo CD syncs within a minute. Check:

```bash
kubectl -n accounts get rollout,hpa,pods -o wide
kubectl -n payments get rollout,hpa,pods -o wide
```

## 5. Switch traffic (5 min)

- GSLB: set DC1 pool down / DR pool primary for `api.bank.example` and `www.bank.example` (TTL is 60 s).
- Confirm App Gateway WAF health probes are green.

## 6. Verify (10 min)

- [ ] Synthetic checks: login, balance enquiry, low-value test payment (test account).
- [ ] SLO dashboards: error rate < 0.1 %, p99 within target.
- [ ] `PatroniSyncStandbyMissing` not firing.
- [ ] Reconciliation started with core banking for payments accepted between the last replayed LSN and the outage.

## 7. Communicate

Status page, internal stakeholders, regulator notification per incident policy (IC owns this).

## Afterwards

Failback is a **planned change**, see [dr-bcp.md](../dr-bcp.md#failback). Don't rush it.
