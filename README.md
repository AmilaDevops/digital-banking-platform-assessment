# Digital Banking Platform

Infrastructure, CI/CD and operations for a digital banking app: two backend services (`accounts-service`, `payments-service`) and a customer SPA.
The primary site is on-prem (VMware vSphere). DR is a warm standby in Azure.

Architecture diagram: [`docs/architecture-diagram.pdf`](docs/architecture-diagram.pdf)

## Stack

| Area | Tool |
|---|---|
| VMs / infra | Terraform (vSphere, Azure for DR) |
| Config / Day-2 | Ansible (hardening, patching, drift check) |
| Kubernetes | kubeadm 1.36, Calico, MetalLB (BGP) |
| Ingress | F5 NGINX Ingress Controller (caching + rate limiting) |
| Database | PostgreSQL 17 + Patroni + HAProxy, pgBackRest backups |
| Secrets | HashiCorp Vault (KV, dynamic DB creds, PKI) + External Secrets |
| CI | GitLab CI, BuildKit, Trivy, Semgrep, gitleaks, cosign |
| CD | Argo CD, Argo CD Image Updater, Argo Rollouts (canary) |
| Registry | Harbor (replicated to ACR for DR) |
| Policy | Kyverno, Pod Security Admission, Azure Policy |
| Monitoring | Prometheus, Alertmanager, Grafana, Loki, Fluent Bit |
| SPA hosting | NGINX on 2 DMZ VMs (outside the cluster) |

## Repo layout

```
terraform/      modules, stacks (onprem, azure-dr, vault-config), environments/{dev,staging,prod}
ansible/        inventories, playbooks, roles
apps/           accounts-service, payments-service (Go), customer-portal (SPA)
charts/         backend-service Helm chart (used by both services)
gitops/         Argo CD apps, per-env values, platform add-ons, platform-config (kustomize)
.gitlab/ ci/    pipeline definition and scripts
tests/policy/   Kyverno policy tests
docs/           design notes, DR, security, network matrix, runbooks, diagram
```

## Key design points

- **Node pools:** `system`, `accounts` (group A) and `payments` (group B). Each pool is tainted, and pods are pinned with nodeSelector + tolerations.
- **HA:** everything runs on at least 2 nodes, spread over 3 racks (vSphere DRS rules + topology spread).
- **Services:** each has HPA, a PDB, anti-affinity, NetworkPolicies and short-lived DB creds from Vault.
- **Ingress:** caches public GET endpoints only. Rate limits are per client IP. The community ingress-nginx is retired, so I used the F5 controller.
- **Releases:** dev and staging are updated automatically by Image Updater. Prod is an MR that pins the image digest, then a canary with automatic rollback.
- **Supply chain:** CI has no cluster access. Only images signed by the pipeline are allowed to run (Kyverno).
- **DR:** async replication to Azure, RPO ≤ 5 min, RTO ≤ 1 h. Failover is manual.

More detail is in `docs/`.

## Assumptions

- One DC with vSphere, 3 racks, SAN storage.
- The network team manages the firewalls, ToR switches and F5. The rules are in `docs/network-firewall-matrix.md`.
- GitLab, Harbor, Artifactory, an S3 object store, the IdP (OIDC) and the SIEM already exist.
- Servers have no direct internet access. Packages and images come through internal mirrors.
- Target is 99.9% availability for the API.
- Cross-border DR replication to Azure is approved by compliance.
- The Go services are simple stand-ins. The focus is the platform.

## Usage

```bash
# infra (also generates the Ansible inventory)
./scripts/tf.sh onprem staging plan -out=tfplan
./scripts/tf.sh onprem staging apply tfplan

# Vault config, then hosts / DB / Kubernetes / SPA
./scripts/tf.sh vault-config staging apply
cd ansible && ansible-playbook -i inventories/staging/hosts.yml playbooks/site.yml

# releases - tag a service, the pipeline does the rest
git tag payments-service/v1.5.0 && git push --tags

# day-2
ansible-playbook -i inventories/prod/hosts.yml playbooks/patch.yml
ansible-playbook -i inventories/prod/hosts.yml playbooks/drift-check.yml --check --diff --skip-tags bootstrap
```

Local checks: `make test validate policy-test lint`

## Not done / next steps

- Not applied to real infra. `terraform validate` runs in CI.
- Inter-zone firewall rules are documented, not automated.
- Harbor config (projects, robot accounts, replication) is not in code yet.
- DR Vault VM and the SPA's DR hosting are in the runbook only.
- K8s secrets encryption uses secretbox. Moving to KMS v2 + Vault Transit is planned.
- Load testing (k6) and a DR drill before go-live.
