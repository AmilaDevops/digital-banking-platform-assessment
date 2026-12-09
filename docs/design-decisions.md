# Design decisions

Short ADR-style notes: the decision, what I considered instead, and why. They're grouped roughly in the order the brief asks for things.

---

## 1. On-prem platform: VMware vSphere + Terraform (`vmware/vsphere`)

**Decision.** VMs on vSphere, created by Terraform from a Packer-built, CIS-hardened Ubuntu 24.04 template. Bootstrap uses cloud-init through guestinfo; everything after first boot is done by Ansible.

**Alternatives.** OpenStack (adds a whole cloud to operate if the bank doesn't already run one). Bare metal with PXE/MAAS/Tinkerbell (best performance, but slower to rebuild and harder to spread over racks without a hypervisor layer).

**Why.** Most banks already run vSphere and have the skills, the backup tooling and the DR processes for it. The provider covers everything I need: port groups, DRS host groups and VM-host rules, anti-affinity and tags. The provider moved from `hashicorp/vsphere` to `vmware/vsphere` in 2025, so the code uses the new source.

**Placement detail.** Each component's VMs are spread round-robin over three racks: one DRS host group per rack, plus a "should run on" VM-host rule per VM group. On top of that, a VM-VM anti-affinity rule stops two members landing on the same host. Both rules are non-mandatory so vSphere HA can still restart VMs during maintenance. The rack name is passed to Kubernetes as `topology.kubernetes.io/zone`, so the same fault domain drives pod spreading.

`lifecycle.ignore_changes` covers the template UUID and cloud-init data. Rebuilding the template or editing cloud-init must never destroy a running node; changing a running node is Ansible's job.

## 2. Hybrid DR in Azure

**Decision.** DC1 is the only primary site. A warm standby runs in Azure: private AKS, a Patroni standby cluster, ACR, Key Vault and immutable Blob storage, connected over IPsec VPN (ExpressRoute when the circuit arrives).

**Alternatives.** A second colo DC (the textbook answer, but capex-heavy and idle 99% of the time). Cold DR from backups only (RTO of days, which isn't acceptable for a bank's digital channel).

**Why.** In this design a warm standby costs a small AKS footprint, three database VMs and storage. It's scaled up only during a DR event or test. The Azure pieces also solve two on-prem problems:

* **Vault auto-unseal.** Vault OSS can't use an on-prem HSM over PKCS#11, because that's an Enterprise feature. A Premium (HSM-backed) Key Vault key gives auto-unseal without anyone typing Shamir shares at 3 a.m.
* **Off-site, immutable backups.** A WORM container protects against ransomware or a compromised admin account deleting backups.

**Caveat.** Cross-border replication needs compliance and regulator sign-off (assumption 10). Without it, the `azure-dr` module is swapped for a second on-prem site and nothing else changes.

## 3. Kubernetes distribution: kubeadm (installed by Ansible)

**Alternatives.** RKE2 (CIS-hardened by default, simpler install). OpenShift (excellent, but licence cost and a large, opinionated platform). Rancher on top of either.

**Why.** kubeadm is upstream and vendor-neutral, and every engineer who has done the CKA knows it. Hardening is explicit in the code where reviewers can see it:

* API server audit policy
* secrets encryption at rest
* OIDC for humans
* `profiling=false`
* restricted TLS cipher suites
* kubelet with `protectKernelDefaults`, `readOnlyPort: 0`, `serverTLSBootstrap` (CSRs approved by kubelet-csr-approver), seccomp default on, and graceful node shutdown

RKE2 would be my second choice and would cut some of this code. That's a reasonable trade if the team prefers it.

* **HA:** three control-plane nodes, one per rack, with stacked etcd on a dedicated thick-provisioned disk and fully reserved memory. **kube-vip** in ARP mode holds the API VIP; it works with any L2 network and needs no external LB. Joining nodes one at a time (`throttle: 1`) protects etcd quorum.
* **CNI: Calico with VXLAN and Calico BGP disabled.** MetalLB owns the BGP sessions to the ToRs, and the two can't both bind port 179 on the same node. VXLAN keeps the pod network independent of the physical network, so the network team doesn't need to route pod CIDRs.
* **Kubernetes version 1.36.** N-1 from the latest at the time of writing, and also available on AKS so the DR cluster matches.

## 4. Node pools and scheduling

Three pools, all tainted:

| Pool | Taint / label | Runs |
|---|---|---|
| `system` | `node-role.bank.io/system=true:NoSchedule` | ingress, Argo CD, Prometheus, Kyverno, ESO, cert-manager |
| `accounts` (group A) | `workload.bank.io/service=accounts:NoSchedule` | accounts-service only |
| `payments` (group B) | `workload.bank.io/service=payments:NoSchedule` | payments-service only |

The brief asks for two groups, one per backend. I added a third, small `system` pool, because ingress and monitoring competing with payments for CPU is exactly the noisy-neighbour problem dedicated pools are meant to avoid.

**Enforcement.** The taint keeps everything else off a pool, and the nodeSelector keeps the service on its own pool. Labels use a custom prefix because NodeRestriction stops kubelets setting `node-role.kubernetes.io/*`. Labels and taints come from the Terraform-generated inventory, and Ansible re-applies them on every run as part of drift remediation.

**Spreading.**

* Rack spread is hard (`DoNotSchedule`), so losing a rack can never take out every replica.
* Host spread is soft (`ScheduleAnyway`) plus preferred anti-affinity, so the HPA can still scale past the node count during a spike. A required host anti-affinity would cap replicas at three.
* `matchLabelKeys: rollouts-pod-template-hash` spreads stable and canary ReplicaSets independently.

## 5. Ingress controller

**Decision.** F5 NGINX Ingress Controller (open source, `nginx/kubernetes-ingress`), with VirtualServer/VirtualServerRoute CRDs.

**Why not the obvious choice.** The community `kubernetes/ingress-nginx` was **retired in March 2026**: no more releases, bug fixes or CVE patches. Running an unpatched internet-facing component would be the first audit finding in a bank.

**Comparison against the brief's requirements (caching and rate limiting):**

| Option | Rate limiting | HTTP caching | Notes |
|---|---|---|---|
| **F5 NGINX IC (OSS)** | Policy CRD | Native NGINX `proxy_cache` (opt-in snippets) | Maintained; same engine as the SPA tier and the F5 |
| Traefik | Middleware (per instance) | Enterprise only | |
| Contour / Envoy Gateway | Local + global (Redis) | No HTTP cache | |
| Kong OSS | Plugin | proxy-cache plugin | Viable; more moving parts, OSS image future uncertain |
| HAProxy IC | Yes | Small object cache only | |

**How it's set up.**

* The platform team owns the `api.bank.example` VirtualServer: TLS, the WAF-only allow-list and the 404 default. Each service team owns a VirtualServerRoute in its namespace, delegated by path. Teams can't change TLS or the host.
* **Caching** is opt-in per path. Only public reference data (`/api/accounts/v1/products`) is cached for 60 seconds, with `proxy_cache_lock` and stale-while-error. Anything carrying an `Authorization` header bypasses the cache, and the app also sends `Cache-Control: no-store` on customer data. Two independent controls, so a misconfiguration in one place can't leak another customer's balance.
* **Rate limiting** is per client IP. The real IP is taken from the WAF's X-Forwarded-For, trusted only from the WAF's self-IPs. Limits are 50 r/s for accounts and 10 r/s for payments, returning 429.
* Snippets have to be enabled for the cache. That's a known injection vector (the 2025 ingress-nginx CVEs were in this class), so a **Kyverno allow-list** permits only `proxy_cache*`, `proxy_no_cache` and the `X-Cache-Status` header in app namespaces. There's a test for it in `tests/policy`.
* **Medium term:** the VirtualServer/Route split maps directly onto Gateway API (Gateway/HTTPRoute) and NGINX Gateway Fabric.

## 6. Load balancing on-prem: MetalLB (BGP + BFD) behind the F5

The F5 pair in the DMZ is the internet-facing load balancer and WAF; the bank already has it. Inside the APP zone, MetalLB announces the ingress Service VIP over **BGP** to both ToR switches, which spread traffic over the system nodes with ECMP. **BFD** detects a dead node in about 900 ms; plain BGP hold timers take tens of seconds. `externalTrafficPolicy: Local` keeps the source IP and avoids a second hop, and MetalLB only announces from nodes that actually run an ingress pod.

I chose BGP over L2 mode because L2 mode has a single active node per VIP and failover depends on gratuitous ARP. BGP gives active-active and fast, deterministic failover.

## 7. Database: Patroni on VMs (not in Kubernetes)

**Alternatives.** CloudNativePG in-cluster (a very good operator). A managed DB (not available on-prem).

**Why VMs.**

* The DBA team already operates VMs.
* Backup and patching are well understood.
* Kubernetes can be rebuilt (it's all GitOps) without touching the stateful layer.

The bigger reason is the blast radius: an etcd or Kubernetes upgrade problem can't take the ledger down with it.

**Configuration.**

* 3 nodes, one per rack. etcd is co-located as the DCS, with mutual TLS everywhere.
* `synchronous_mode: true` (prod and staging). A commit is acknowledged only once it's on two nodes, so losing a node or a rack loses no data. `synchronous_mode_strict: false` is a deliberate trade-off: if two nodes are lost, the survivor keeps accepting writes rather than stopping the bank. I flagged this for the risk register. Flipping it to `true` is one line.
* `maximum_lag_on_failover: 1MB`. A badly lagging replica is never promoted.
* **HAProxy** health-checks the Patroni REST API (`/primary`, `/replica?lag=10MB`). Failover needs no DNS or VIP change; HAProxy follows the leader within about 4 seconds. Only an HAProxy node failure moves the keepalived VIP.
* pg_hba allows TLS with SCRAM only. Each database is reachable only by members of its own group role, and only from the LB, the app subnets and Vault.
* **pgaudit** logs DDL, role changes and writes.

## 8. Secrets: HashiCorp Vault on VMs

* 3-node Raft cluster in the SEC/MGMT zone, outside Kubernetes. Vault has to be up *before* the cluster (it issues the cluster's own encryption key and certificates), and rebuilding the cluster mustn't touch secrets.
* **Auto-unseal** with an HSM-backed key in Azure Key Vault (see ADR 2). Recovery keys are split 3-of-5 between key custodians. `vault operator init` is a manual, witnessed ceremony and is deliberately not automated.
* **What uses Vault:**
  * External Secrets Operator: KV for static config.
  * The **database engine:** apps get 24-hour Postgres users that inherit from a NOLOGIN group role, revoked on expiry. No static application DB passwords exist anywhere.
  * PKI: host certs for Postgres, etcd, Patroni and Vault, plus cert-manager for ingress.
  * Transit: cosign signs images with a non-exportable key.
  * The SSH CA: 30-minute certificates for Ansible and deploy jobs.
* **CI authenticates with GitLab OIDC ID tokens.** Roles are bound to the project path and `ref_protected=true`, so a feature-branch pipeline can't sign images or read prod secrets.
* Every Vault mount, role and policy is in Terraform (`modules/vault-config`) and reviewed like code.
* **Licence note.** Vault moved to BSL in 2023. If that's a concern, OpenBao is a fork that drops in for everything used here.

## 9. Storage: vSphere CSI on SAN

On vSphere the native CSI driver is the obvious choice. It uses vCenter storage policies, supports volume expansion and works with the array's replication. Two classes: `vsphere-gold` (replicated LUNs, `Retain`) and `vsphere-silver` (caches and scratch). Little in the cluster is stateful: Prometheus, Loki caches and Velero's working data. Business data lives in Patroni. I didn't pick Longhorn or Rook-Ceph because running a second storage system on top of an enterprise SAN adds risk without adding value.

## 10. SPA hosting: NGINX in the DMZ (not in Kubernetes, not a public CDN)

* **Cost:** two small VMs that are already in the DMZ, behind the WAF. **Latency:** customers are domestic and close to DC1; a CDN would gain little. **Scale:** static files served from page cache plus NGINX `open_file_cache` handle tens of thousands of requests per second per node.
* **Caching:**
  * Content-hashed JS and CSS are served with `max-age=1y, immutable`.
  * `index.html` is served `no-store`, so a release takes effect on the next navigation.
  * The F5 can cache the hashed assets as well.
* **Security:** strict CSP (`script-src 'self'`, no inline scripts, checked in CI), HSTS, frame-ancestors none, a rate limit and nothing but static files on the box.
* **Releases** are immutable directories with an atomic `current` symlink switch, done one node at a time behind the VIP, with health checks. Rollback is one command.
* **When I'd add a CDN:** if the bank expands regionally or needs extra DDoS absorption, I'd put a CDN (Azure Front Door, Akamai or Cloudflare) in front for static assets only. It works as-is because the assets are immutable and hashed.

## 11. Release strategy: canary with automated analysis

**Decision.** Argo Rollouts canary. Accounts goes 25% → 50% → 100% with pauses. Payments is slower: 10% → 25% → 50% → 100% with longer pauses. At each step an AnalysisTemplate queries Prometheus *for the canary pods only*. A success rate below 99.5% (99.8% for payments) or p99 above the threshold aborts the release and rolls back automatically.

**Why canary over blue-green for a bank.**

* **Blast radius.** A bad release reaches a fraction of customers for a few minutes, not everyone at the switch.
* **Capacity.** Blue-green needs double the capacity on dedicated, finite on-prem node pools. A canary with `maxSurge: 25%` needs a quarter.
* **Evidence.** Promotion is driven by production metrics, not by someone watching a dashboard, and every decision is recorded in the AnalysisRun, which is good audit evidence.
* **Database.** With either strategy, schema changes must be backward compatible (expand → migrate → contract). Canary forces that discipline, which is a good thing.

**Trade-off.** Without a traffic router, the weight is achieved by replica ratio. That's accurate enough at our replica counts. For precise 1% canaries I'd move to Gateway API (ADR 5). Rolling updates stay as a fallback (`rollout.enabled: false` in the chart).

**Zero downtime at the pod level.**

* The readiness probe goes false on SIGTERM.
* A preStop `sleep` of 10 seconds plus the app's own 5-second drain gives endpoints time to update before connections close.
* `maxUnavailable: 0`.
* A PDB with `unhealthyPodEvictionPolicy: AlwaysAllow`, so a stuck pod never blocks node drains.

## 12. CI/CD: GitLab CI + Argo CD (GitOps)

* **GitLab** is self-managed, so CI lives inside the bank alongside the code. Runners use the Kubernetes executor with **no privileged pods** (rootless BuildKit, no docker socket).
* **Pull-based deploys.** CI has *no* Kubernetes credentials. Argo CD in each cluster pulls from Git. A compromised pipeline can push an image, but Kyverno only admits it if it's signed by the protected-branch signing role.
* **Supply chain:**
  * gitleaks over the full history
  * Semgrep with vendored rules, including house rules: no float money, no logging PANs or tokens
  * govulncheck (reachability-based)
  * `trivy config` for IaC
  * Trivy image scan: fails on HIGH/CRITICAL that have a fix; risk acceptances expire
  * SPDX SBOM
  * BuildKit provenance
  * cosign signature plus SBOM attestation, both verified at admission
* **Promotion:**
  * Dev and staging are hands-off (Image Updater writes the new tag to Git as a signed commit).
  * Prod is a merge request that pins the **digest** tested in staging. It needs two code-owner approvals and a change ticket.
  * Prod sync windows block automated syncs during the month-end batch.
* **Terraform** plans on every MR and applies only from main through protected environments. `resource_group` serialises applies per state on top of the backend lock. A plan-summary step refuses plans that would destroy stateful resources.

## 13. Terraform repository and state

* **Modules** hold the logic; **stacks** are thin root modules; **environments** hold only data (`<stack>.tfvars`, `<stack>.backend.hcl`). One wrapper (`scripts/tf.sh`) always pairs the right backend with the right var file and uses `-reconfigure`, so you can't accidentally plan prod against dev's state.
* **State: GitLab-managed Terraform state (HTTP backend).** It gives locking, versioning, encryption at rest and project RBAC, and it reuses a system we already run and back up. One state per stack per env keeps the blast radius small; the DR stack can never plan against on-prem resources.
* **Alternative:** the S3 backend on the on-prem object store with `use_lockfile` (Terraform 1.10+), or the `pg` backend. Both are valid; I preferred not to make state depend on storage the state itself provisions.
* The Ansible inventory is **generated from Terraform outputs**, so the IP plan exists in exactly one place.

## 14. Configuration management: Ansible

Ansible complements Terraform: Terraform creates the VMs, Ansible owns everything inside them.

* `baseline` (CIS-ish hardening, auditd, SIEM forwarding, nftables, SSH, admin users)
* containerd and kubeadm
* Patroni, HAProxy, Vault, the SPA tier
* host certificates from Vault PKI

**Day 2:**

* `patch.yml` patches each tier without downtime: Vault steps down, Patroni switches over before the leader is patched, Kubernetes nodes are drained and uncordoned under PDBs.
* `drift-check.yml` runs nightly in `--check --diff`. Non-prod remediates automatically. In prod a person approves, because "drift" there may be an emergency fix that first has to be back-ported into Git.
* Held packages (kubelet, kubeadm, containerd, vault) are upgraded only by explicit, reviewed version bumps.

## 15. Observability

* **Metrics:** kube-prometheus-stack (2 Prometheus replicas, 3 Alertmanagers). VMs outside the cluster (node_exporter, postgres_exporter, Patroni, HAProxy, Vault) are scraped through ScrapeConfig CRDs, so there's one monitoring system for everything.
* **SLOs:** each service ships recording rules plus multi-window, multi-burn-rate alerts (14.4× over 1h/5m pages, 6× over 6h/30m opens a ticket), p99 latency and minimum ready replicas. Platform alerts cover Patroni leader and sync standby, DR replication lag, backup freshness, Vault sealed or no active node, ingress replicas, Kyverno availability, certificate expiry and Argo CD drift. The Watchdog alert is wired to an external dead man's switch.
* **Logs:** Fluent Bit sends to Loki for operations and also ships the kube-apiserver audit log and ingress access logs to the SIEM over TLS. Host auditd goes to the SIEM through rsyslog. Sentry or OpenTelemetry tracing would be the next step.
