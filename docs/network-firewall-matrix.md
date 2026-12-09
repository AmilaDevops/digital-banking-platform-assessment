# Network zones and firewall matrix

## Zones and IP plan

| Zone | VLAN prod / stg / dev | Subnet (prod) | Contents | Gateway |
|---|---|---|---|---|
| DMZ | 110 / 210 / 310 | 10.10.10.0/24 | F5 self-IPs (.2–.14), SPA web (.11–.12), SPA VIP .10 | internal FW |
| APP | 120 / 220 / 320 | 10.10.20.0/23 | ToR peers .2/.3, K8s API VIP .5, CP .11–.13, system .21–.23, accounts .31–.33, payments .41–.43 | internal FW |
| APP (LB) | routed via BGP | 10.10.22.0/27 | MetalLB pool: ingress VIP 10.10.22.10 | ToR |
| DATA | 130 / 230 / 330 | 10.10.30.0/24 | PG VIP .10, Patroni .11–.13, HAProxy .21–.22 | internal FW |
| SEC/MGMT | 140 / 240 / 340 | 10.10.40.0/24 | Vault VIP .10, Vault .11–.13 | internal FW |
| Shared mgmt | n/a | 10.0.40.0/24 | bastion, GitLab runners, Ansible | core |
| Azure DR | n/a | 10.50.0.0/16 | GatewaySubnet .0/27, PE .64/26, WAF .128/26, data 10.50.1.0/24 (ILB .10, PG .11–.13), AKS system 10.50.4.0/24, AKS workload 10.50.8.0/22 | VPN GW |

Staging uses `10.20.x`, dev uses `10.30.x`, with the same host numbering. Kubernetes internal CIDRs (not routed): pods 172.16.0.0/16, services 172.17.0.0/16; AKS overlay 172.20.0.0/16 and 172.21.0.0/16.

## Inter-zone rules (enforced on the internal firewall pair)

Default: **deny and log**. Rules are stateful (return traffic allowed).

| # | Source | Destination | Port/proto | Purpose |
|---|---|---|---|---|
| 1 | Internet | F5 public VIPs | 443/tcp | customer HTTPS (geo-blocking + WAF on F5) |
| 2 | F5 self-IPs 10.10.10.0/28 | SPA VIP 10.10.10.10 | 443/tcp | static SPA |
| 3 | F5 self-IPs 10.10.10.0/28 | Ingress VIP 10.10.22.10 | 443/tcp | API |
| 4 | APP 10.10.20.0/23 | PG VIP 10.10.30.10 | 5000, 5001/tcp | Postgres RW / RO via HAProxy |
| 5 | APP 10.10.20.0/23 | Vault VIP 10.10.40.10 | 8200/tcp | ESO, cert-manager |
| 6 | SEC 10.10.40.0/24 | PG VIP | 5000/tcp | Vault database engine |
| 7 | APP (Prometheus) | DATA, SEC, DMZ hosts | 9100, 9187, 8008, 8404, 8200/tcp | metrics |
| 8 | All zones | SIEM collector | 6514/tcp | syslog over TLS |
| 9 | All zones | NTP / DNS | 123/udp, 53/udp+tcp | infrastructure |
| 10 | All zones | Artifactory / Harbor | 443/tcp | packages, images (no internet egress) |
| 11 | Shared mgmt 10.0.40.0/24 | all zones | 22/tcp | Ansible / bastion (SSH certs) |
| 12 | Shared mgmt | APP K8s API VIP | 6443/tcp | kubectl via bastion (OIDC) |
| 13 | Shared mgmt | SEC Vault | 8200/tcp | CI → Vault |
| 14 | APP (Argo CD) | GitLab | 443/tcp | GitOps pull |
| 15 | DATA Patroni | Azure 10.50.1.0/24 | 5432/tcp | replication to DR (IPsec) |
| 16 | Azure 10.50.1.0/24 | DATA Patroni | 5432, 8008/tcp | after failback, reverse replication |
| 17 | SEC Vault | Azure Key Vault private endpoint 10.50.0.64/26 | 443/tcp | auto-unseal |
| 18 | DATA, SEC | Azure Blob private endpoint | 443/tcp | pgBackRest repo2, Vault snapshots |
| 19 | ToR switches | system nodes | 179/tcp, 3784/udp | BGP + BFD (MetalLB) |

Explicitly **not** allowed: DMZ → DATA/SEC, APP → SEC except Vault 8200, any zone → internet, Azure → DC1 except rules 16–17.

## Host firewall (nftables, every non-k8s VM)

Default drop. SSH only from mgmt, node_exporter only from Prometheus subnets, VRRP between keepalived peers. Per-role extras:

* **Patroni:** 5432 from apps, LB, peers and DR; 8008 from LB and peers; 2379/2380 between peers; 9187 from Prometheus.
* **HAProxy:** 5000/5001 from apps and Vault; 8404 from Prometheus.
* **Vault:** 8200 from k8s, mgmt and DR AKS; 8201 between peers.
* **SPA web:** 443 from the F5 self-IPs only.

Source: `ansible/playbooks/group_vars/*.yml`. Kubernetes nodes are excluded because Calico manages their dataplane.

## In-cluster (Calico / NetworkPolicy)

* `default-deny-all` (ingress + egress) in each app namespace, protected by Kyverno against deletion.
* The chart adds: ingress from `nginx-ingress` and `monitoring` namespaces on the http port, egress to kube-dns, egress to the PG VIP on 5000/5001, and declared east-west flows (payments → accounts:8080).
* App namespaces can't create LoadBalancer or NodePort Services (Kyverno plus a ResourceQuota of 0).
