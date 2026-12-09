# Digital Banking Platform: on-prem infrastructure, delivery and operations

This repo is my submission for the Surge Global DevOps (BFSI) technical assessment. It covers the infrastructure, delivery pipeline and operations design for a digital banking application: two backend services (`accounts-service`, `payments-service`) and a customer-facing SPA. The application runs mainly in the bank's own data centre on VMware vSphere, and a warm-standby disaster recovery (DR) site runs in Azure.

None of this has been applied to real infrastructure, as the brief allows. Everything is written so that it would provision and run, and I checked as much as I could offline (see [How this was validated](#how-this-was-validated)).

**Architecture diagram:** [`docs/architecture-diagram.pdf`](docs/architecture-diagram.pdf). It has three pages: the hybrid architecture, the CI/CD and GitOps flow, and the network zones with the flow matrix. The diagrams are generated from code in `docs/diagrams/`.

---

## Contents

1. [Summary of the design](#1-summary-of-the-design)
2. [Repository layout](#2-repository-layout)
3. [How the brief maps to this repo](#3-how-the-brief-maps-to-this-repo)
4. [Assumptions](#4-assumptions)
5. [Environments](#5-environments)
6. [How to use it](#6-how-to-use-it)
7. [How this was validated](#7-how-this-was-validated)
8. [Known gaps and what I'd do next](#8-known-gaps-and-what-id-do-next)

Detailed write-ups:

| Document | What's in it |
|---|---|
| [docs/design-decisions.md](docs/design-decisions.md) | Each major choice, the alternatives and why I picked what I did |
| [docs/reliability-nfrs.md](docs/reliability-nfrs.md) | How the design reaches 99.9%+, failure-mode table, latency, capacity |
| [docs/dr-bcp.md](docs/dr-bcp.md) | Backup/replication, RTO/RPO per scenario, failover and failback |
| [docs/security-compliance.md](docs/security-compliance.md) | Secrets, IAM, segmentation, audit, PCI-DSS-style control mapping |
| [docs/network-firewall-matrix.md](docs/network-firewall-matrix.md) | VLANs, IP plan, every allowed flow |
| [docs/runbooks/](docs/runbooks/) | DR failover, Postgres failover, SLO burn, patching |

---

## 1. Summary of the design

```
Customers ─► GSLB/DNS ─► ISP DDoS scrubbing ─► Perimeter FW ─► F5 (WAF, geo-block, TLS)
                                                                 │
                       ┌─────────────────────────────────────────┴───────────────┐
                       ▼ static                                                  ▼ /api
             SPA: NGINX x2 + keepalived (DMZ)                  Internal FW ─► MetalLB VIP (BGP+BFD to ToR)
                                                                                 ▼
                                                    NGINX Ingress x3 (system pool) - cache + rate limit
                                                          ▼                             ▼
                                         accounts-service (node group A)   payments-service (node group B)
                                                          └──────────────┬──────────────┘
                                                                         ▼  TLS, Vault-issued creds
                                                      HAProxy x2 + VIP ─► Patroni/PostgreSQL x3 (sync)
                                                                         │ async WAL stream (IPsec)
                                                                         ▼
                                              Azure DR: Patroni standby x3, private AKS, ACR, Key Vault
```

The main decisions, in short:

* **Platform:** VMware vSphere, provisioned with Terraform (`vmware/vsphere` provider). I spread VMs over three racks using DRS host groups and VM-host "should" rules. Kubernetes is self-managed with **kubeadm**, installed by Ansible. It runs three control-plane nodes with stacked etcd and a kube-vip API VIP.
* **Node pools:** `system` (ingress, Argo CD, monitoring, policy), **node group A** (`accounts`) and **node group B** (`payments`). Each pool is tainted. Pods land on their own pool through nodeSelector and toleration, and are spread over racks with `topology.kubernetes.io/zone`, which Terraform sets from the rack.
* **Networking:** four security zones on their own VLANs (DMZ, APP, DATA, SEC/MGMT) with a firewall between them. Hosts also run nftables. Inside the cluster, Calico (VXLAN) enforces default-deny NetworkPolicies. The load balancer is MetalLB in BGP mode, peered with the ToR switches, with BFD so failover takes under a second.
* **Ingress:** **F5 NGINX Ingress Controller** (open source). The community `ingress-nginx` was retired in March 2026 and no longer gets security fixes, so a bank can't run it. The F5 controller supports caching (proxy_cache plus per-route opt-in) and rate limiting (Policy CRD) natively. The reasoning is in [design-decisions.md](docs/design-decisions.md#5-ingress-controller).
* **Data:** PostgreSQL 17 on VMs, managed by **Patroni** (etcd as the DCS). Replication is synchronous within the site, so RPO is 0 if a node or rack fails. HAProxy health-checks the Patroni API so it always routes to the current leader. **pgBackRest** backs up to the on-prem S3 store and to an immutable Azure Blob container.
* **Secrets:** **HashiCorp Vault**, a 3-node Raft cluster on VMs. It auto-unseals with an HSM-backed key in Azure Key Vault. Apps get **short-lived Postgres credentials** from Vault's database engine through External Secrets. Certificates come from Vault PKI, and images are signed with a Vault Transit key that can't be exported.
* **Storage:** vSphere CSI on SAN-backed datastores (storage policy `gold` = replicated LUNs).
* **SPA:** NGINX on two DMZ VMs, outside Kubernetes. Hashed assets are cached as immutable, `index.html` is never cached, and releases switch atomically by symlink.
* **CI/CD:** self-managed **GitLab CI** on Kubernetes runners. The pipeline runs lint, unit tests, SAST, secret scanning, govulncheck and an IaC scan. It builds with rootless BuildKit, scans with Trivy (the build fails on HIGH/CRITICAL), produces an SBOM, signs with cosign and pushes to Harbor.
* **Delivery:** GitOps with **Argo CD**. **Argo CD Image Updater** promotes new images in dev and staging. Promotion to prod is a merge request that pins the image digest. **Argo Rollouts** runs canaries with Prometheus analysis and rolls back automatically. CI holds no cluster credentials.
* **Governance:** **Kyverno** enforces approved registries, signature and SBOM verification, no `:latest`, requests and probes, labels, a snippet allow-list, ClusterIP-only Services and no exec into app pods. Pod Security Admission is `restricted` in app namespaces. **Azure Policy** covers the DR side.
* **Observability:** kube-prometheus-stack, Loki and Fluent Bit. Each service has multi-window, multi-burn-rate SLO alerts. Kubernetes API audit logs and ingress logs also go to the SIEM.
* **DR:** warm standby in Azure. RPO is 5 minutes or less, and RTO is 1 hour or less once a disaster is declared. Failover is declared by a person, not automatic, to avoid split-brain between sites. Details are in [dr-bcp.md](docs/dr-bcp.md).

## 2. Repository layout

```
.
├── terraform/
│   ├── modules/                 # reusable building blocks
│   │   ├── vsphere-vm-group/    # cloned VMs + cloud-init + DRS anti-affinity / rack pinning
│   │   ├── vsphere-network/     # port groups (VLAN per zone) on the distributed switch
│   │   ├── vsphere-fault-domains/  # DRS host group per rack
│   │   ├── k8s-cluster/         # control plane + system / accounts / payments pools
│   │   ├── postgres-ha/         # Patroni nodes + HAProxy pair
│   │   ├── vault-cluster/  static-web/  ansible-inventory/
│   │   ├── azure-dr/            # VNet, VPN, private AKS, ACR, Key Vault, immutable Blob, Patroni standby, ILB, Azure Policy
│   │   └── vault-config/        # Vault engines, auth, roles, policies as code
│   ├── stacks/                  # root modules (one state per stack per env)
│   │   ├── onprem/  azure-dr/  vault-config/
│   └── environments/{dev,staging,prod}/   # <stack>.tfvars + <stack>.backend.hcl
├── ansible/
│   ├── inventories/{dev,staging,prod,dr}/  # hosts.yml is rendered by Terraform
│   ├── playbooks/               # site, baseline, k8s-cluster, postgres, vault, spa-web, patch, drift-check
│   └── roles/                   # baseline (CIS-ish hardening), kubernetes_*, patroni, pg_haproxy, vault, spa_web, keepalived, pki_cert...
├── apps/
│   ├── accounts-service/        # Go, stdlib only, Dockerfile (distroless, ~6 MB)
│   ├── payments-service/        # Go, idempotent payment API
│   └── customer-portal/         # SPA (dependency-free build, content-hashed assets)
├── charts/backend-service/      # one Helm chart for both services (Rollout, HPA, PDB, NetPol, ESO, VSR, SLO rules...)
├── gitops/
│   ├── clusters/{dev,staging,prod,dr}/   # Argo CD root: ApplicationSets, AppProjects, ImageUpdater
│   ├── apps/<service>/values-<env>.yaml  # the only place image tags change
│   ├── platform/<component>/values.yaml  # Argo CD, MetalLB, ingress, cert-manager, ESO, Kyverno, monitoring, logging, Velero, CSI...
│   └── platform-config/         # kustomize base + overlays: namespaces, RBAC, policies, MetalLB, issuers, alerts
├── .gitlab-ci.yml  .gitlab/ci/  ci/scripts/   # pipeline
├── tests/policy/                # Kyverno policy unit tests (good + bad fixtures)
├── scripts/tf.sh                # terraform wrapper: right backend + var-file per env
└── docs/                        # design docs, runbooks, architecture-diagram.pdf
```

## 3. How the brief maps to this repo

| Brief item | Where |
|---|---|
| On-prem (vSphere) via Terraform, optional cloud DR (justified) | `terraform/stacks/onprem`, `terraform/modules/azure-dr`, [ADR 1-2](docs/design-decisions.md) |
| Self-managed K8s: node pools, RBAC, NetPol, PSS | `ansible/roles/kubernetes_*`, `gitops/platform-config/base/{namespaces,security}` |
| 2 node groups, scheduling via affinity/taints | `terraform/environments/*/onprem.tfvars` (`node_pools`), chart `nodePool`, topology spread |
| Config management + Day-2 (patching, hardening, drift) | `ansible/roles/baseline`, `playbooks/patch.yml`, `playbooks/drift-check.yml`, CI `drift:*` |
| On-prem networking, VLANs, firewall rules, LB | `modules/vsphere-network`, `roles/baseline/templates/nftables.conf.j2`, MetalLB, [firewall matrix](docs/network-firewall-matrix.md) |
| Self-hosted secret store + policies | `ansible/roles/vault`, `terraform/modules/vault-config` (+ `policies/*.hcl`) |
| On-prem storage + HA database | vSphere CSI (`gitops/platform/vsphere-csi`), `roles/patroni`, `roles/pg_haproxy` |
| 2 backends via Helm, PDB, anti-affinity, HPA, dedicated pools | `apps/*`, `charts/backend-service` |
| Ingress with caching + rate limiting, justified | `gitops/platform/nginx-ingress/values.yaml`, chart `templates/ingress.yaml` |
| Static SPA outside the cluster + caching | `apps/customer-portal`, `ansible/roles/spa_web`, `ci/scripts/deploy-spa.sh` |
| CI/CD: build, optimised Dockerfile, security scanning, registry, deploy | `.gitlab-ci.yml`, `.gitlab/ci/*`, `apps/*/Dockerfile`, `ci/scripts/*` |
| Release strategy (canary) + why | chart `rollout` values, `templates/analysistemplate.yaml`, [ADR 11](docs/design-decisions.md#11-release-strategy-canary-with-automated-analysis) |
| Bonus: Argo CD + Image Updater | `gitops/clusters/*`, `gitops/clusters/{dev,staging}/image-updater.yaml` |
| Monitoring + SLA alerting | `gitops/platform/kube-prometheus-stack`, chart `prometheusrule.yaml`, `platform-config/base/monitoring` |
| Governance (Kyverno, Azure Policy) | `gitops/platform-config/base/kyverno/`, `terraform/modules/azure-dr/policy.tf` |
| Security & audit (secrets, RBAC, segmentation, audit logs) | [security-compliance.md](docs/security-compliance.md) |
| DR/BCP (RTO/RPO, failover) | [dr-bcp.md](docs/dr-bcp.md), [runbooks/dr-failover.md](docs/runbooks/dr-failover.md) |
| Terraform repo structure + remote state with locking | `terraform/` layout, `*.backend.hcl` (GitLab-managed state, HTTP backend with locks) |
| Architecture diagram (PDF) | `docs/architecture-diagram.pdf` |

## 4. Assumptions

The brief is open-ended, so these are the assumptions I worked from. Changing one of them changes parts of the design.

**Site and infrastructure**

1. There is one primary data centre (DC1) running VMware vSphere 8 with vCenter and a distributed switch. It has **three racks** (fault domains) with at least two ESXi hosts each. A second bank-owned DC isn't available yet, which is why DR goes to Azure (ADR 2).
2. Shared storage is SAN-backed VMFS, with vCenter storage policies for "gold" (array-replicated) and "silver".
3. The network team owns the perimeter and internal firewall pairs, the ToR switches and the F5 BIG-IP pair in the DMZ. They implement the rules in `docs/network-firewall-matrix.md`. I don't manage those devices with Terraform here, but the matrix is written so it can be turned into config (for example with the `panos` or `bigip` providers).
4. Some services already exist and are out of scope: **GitLab** (self-managed), **Harbor**, an **Artifactory** proxy for apt/Go/npm/Terraform providers, an S3-compatible **object store** (Ceph RGW / StorageGRID), the corporate **IdP** (Keycloak/Entra with OIDC and groups), DNS/NTP, the internal root CA (offline) and a **SIEM**.
5. Servers have no direct internet access. All packages and images come through Artifactory and the Harbor proxy cache. URLs in the code that point to public repos (pkgs.k8s.io, PGDG, HashiCorp) would point at Artifactory remotes in the bank. I left them recognisable on purpose.
6. VM templates are Ubuntu 24.04, built with Packer to a CIS Level 1 baseline with cloud-init's VMware datasource enabled. Building the template is out of scope.

**Application**

7. The two services are stateless and keep their state in PostgreSQL. The Go code here is a deliberately thin stand-in (in-memory data). It does behave the way the platform expects: JSON logs, `/metrics`, separate liveness and readiness, graceful drain on SIGTERM, correct `Cache-Control`, and idempotency keys on payments.
8. The SPA is a static bundle. It's internet-facing, but behind the bank's WAF rather than a public CDN (ADR 10).

**Regulatory and operational**

9. "Bank-grade" here means PCI-DSS-style controls (segmentation, least privilege, encryption in transit and at rest, audit logging, change control) **without** formal certification, as the brief says.
10. Replicating customer data to the DR region (`centralindia`, the nearest region with three availability zones) is assumed to be **approved by compliance and the regulator**. If it weren't, the same design would point at a second on-prem DC instead. The Azure module is the only part that would change.
11. Targets: **99.9% monthly availability** for the API (about 43 minutes of downtime a month), p99 latency under 300 ms (accounts) and 600 ms (payments). DR: **RPO 5 minutes or less, RTO 1 hour or less** for a full site loss. Site failover is a **human decision**, never automatic.
12. Changes to prod need a change ticket and two approvals. Code owners and protected environments enforce this in GitLab.

## 5. Environments

| | dev | staging | prod | dr (Azure) |
|---|---|---|---|---|
| Purpose | integration, every merge to main | release candidates, prod-like | customer traffic | warm standby |
| Control plane | 1 | 3 | 3 | AKS (managed) |
| Pools system / A / B | 2 / 2 / 2 | 2 / 2 / 2 | 3 / 3 / 3 (1 per rack) | 3 / 1 / 1 (autoscale up in DR) |
| Postgres | single node | Patroni x3 + HAProxy | Patroni x3 sync + HAProxy | Patroni standby x3 + ILB |
| Vault | 1 node, Shamir unseal | 3, auto-unseal | 3, auto-unseal | uses prod Vault (DR: restored from snapshot) |
| Image promotion | Image Updater: newest `main-<sha>` | Image Updater: newest semver | MR with digest + CAB | same digest as prod (ACR replica) |
| Argo CD sync | auto, prune | auto, prune | auto, no prune, sync windows | auto |
| Kyverno | Enforce | Enforce | Enforce | Enforce (+ Azure Policy) |

Per-env differences live only in `terraform/environments/<env>/*.tfvars`, `ansible/inventories/<env>/group_vars`, `gitops/apps/*/values-<env>.yaml`, `gitops/platform/*/values-<env>.yaml` and `gitops/platform-config/overlays/<env>`. Modules, roles and the chart are shared.

## 6. How to use it

Prerequisites: Terraform 1.9 or later, Ansible core 2.17 or later (`ansible-galaxy collection install -r ansible/requirements.yml`), Helm 3, kustomize, kubeconform and the Kyverno CLI. Everything normally runs from the pipeline. These are the equivalent manual steps.

```bash
# 1. Infrastructure (VMs, port groups, DRS rules) - also renders the Ansible inventory
export TF_HTTP_USERNAME=<gitlab user> TF_HTTP_PASSWORD=<token>     # state backend
export VSPHERE_USER=... VSPHERE_PASSWORD=...                        # from Vault in CI
./scripts/tf.sh onprem staging plan -out=tfplan
./scripts/tf.sh onprem staging apply tfplan

# 2. Vault: initialise once (manual, witnessed ceremony - recovery keys 3-of-5), then config as code
ansible-playbook -i ansible/inventories/staging/hosts.yml ansible/playbooks/vault.yml
./scripts/tf.sh vault-config staging apply

# 3. Hosts, database, Kubernetes, SPA tier - and the one-time Argo CD bootstrap
cd ansible && ansible-playbook -i inventories/staging/hosts.yml playbooks/site.yml

# 4. From here on Argo CD deploys everything in gitops/clusters/staging (platform add-ons,
#    platform-config, the two services). Releasing = tagging:
git tag payments-service/v1.5.0 && git push --tags      # -> build, scan, sign -> staging
#    then press "svc:promote-prod" in the tag pipeline -> MR -> approvals -> canary in prod

# 5. DR site
./scripts/tf.sh azure-dr prod apply
ansible-playbook -i ansible/inventories/dr/hosts.yml ansible/playbooks/postgres.yml   # standby cluster
```

Day-2:

```bash
ansible-playbook -i inventories/prod/hosts.yml playbooks/patch.yml          # rolling OS patching
ansible-playbook -i inventories/prod/hosts.yml playbooks/drift-check.yml --check --diff --skip-tags bootstrap
make test validate policy-test                                               # local checks
```

## 7. How this was validated

I couldn't reach vCenter, Azure or a cluster, so I tested what can be tested offline:

* **Go services:** `go vet`, `gofmt` and unit tests pass. I also built the binaries and smoke-tested them, including graceful shutdown on SIGTERM. The tests cover cache headers, auth on account data, readiness, the metrics format, payment idempotency (replay, and key reuse with a different body) and money validation.
* **SPA:** `node --test` passes and the build produces content-hashed assets.
* **Helm chart:** rendered for both services and all four environments (118 objects). Every object passed **kubeconform `-strict`**, including the CRDs (Rollout, AnalysisTemplate, VirtualServerRoute, Policy, ExternalSecret, VaultDynamicSecret, ServiceMonitor, PrometheusRule).
* **platform-config:** `kustomize build` passes for all overlays and the output is kubeconform-valid. The Argo CD ApplicationSets, AppProjects and ImageUpdater CRs validate as well.
* **Kyverno:** `kyverno test tests/policy` passes 10 of 10. The chart's real output passes every policy, and the bad fixtures (snippet injection, NodePort, `:latest`, a foreign registry, a wrong label) are rejected.
* **Ansible:** `ansible-lint` passes on the **production** profile with 0 failures. `--syntax-check` passes for site, patch and drift-check against all inventories. I also rendered the key templates with real inventory data (kubeadm config and join config, Patroni, pg_hba, nftables, HAProxy, keepalived, Vault, NGINX) and checked the YAML parses.
* **Terraform:** every `.tf`, `.tfvars` and `.hcl` file parses, and formatting follows `terraform fmt` alignment. I checked provider arguments against the current `vmware/vsphere` and `azurerm` 5.x docs. I could **not** run `terraform validate` because the provider registry isn't reachable from where I built this. That's the first thing CI runs (`tf:validate`).
* **Shell:** every script passes `shellcheck`. **YAML:** `yamllint` is clean apart from one long line.

## 8. Known gaps and what I'd do next

I'd rather list these than have them found in review:

* **No real apply.** Terraform hasn't been planned against a real vCenter or Azure subscription. I'd expect small fixes the first time `terraform validate` and a plan run, as usual.
* **Secrets encryption at rest uses `secretbox` with a key from Vault.** The target is the KMS v2 provider backed by Vault Transit, so the key never sits on disk. That needs a KMS plugin I'd want to test properly first.
* **Canary uses replica-ratio weighting, not a traffic router.** That's fine at 3 to 12 replicas. For 1% canaries I'd move the API host to Gateway API (NGINX Gateway Fabric) and use the Argo Rollouts Gateway API plugin.
* **Vault OSS has no DR replication.** I covered it with 15-minute Raft snapshots to immutable storage plus a restore runbook. Vault Enterprise DR replication, or OpenBao with an equivalent, would bring Vault's RPO down to seconds. The licence change to BSL is also worth a discussion. OpenBao is a drop-in fork.
* **Inter-zone firewall rules are documented, not coded.** The next step would be a Terraform module for the actual firewall vendor, generated from the same matrix.
* **Two DR pieces are only in the runbook.** The single-node DR Vault VM (restored from snapshot) and the Blob static hosting for the SPA behind App Gateway are described in `docs/runbooks/dr-failover.md`, but they aren't in the `azure-dr` module yet.
* **Harbor configuration** (projects, robot accounts, tag immutability, replication to ACR) is assumed. I'd add it with the `goharbor/harbor` Terraform provider.
* **Service mesh / mTLS between pods** isn't included. Traffic inside the APP zone is protected by NetworkPolicies and TLS to the database. If the security team requires pod-to-pod mTLS, I'd look at Istio ambient or Linkerd, accepting the extra operational load.
* **Load and chaos testing.** Before go-live I'd run k6 load tests against staging to confirm the HPA thresholds, and a game day: kill a rack, kill the Patroni leader, fail over to DR.
