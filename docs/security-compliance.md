# Security and compliance

Controls modelled on PCI-DSS v4.0 and typical central-bank technology risk guidelines. This isn't a certification claim; the aim is to show where each control lives in the code.

## Control mapping

| Area (PCI-DSS req.) | Control | Implemented in |
|---|---|---|
| **1. Network security controls** | 4 zones / VLANs, inter-zone firewall, documented flow matrix | `modules/vsphere-network`, [network-firewall-matrix.md](network-firewall-matrix.md) |
| | Host firewall (default drop, per-role allow-lists) | `roles/baseline/templates/nftables.conf.j2`, `playbooks/group_vars/*.yml` |
| | Pod network default-deny per namespace, app-specific allows | `platform-config/base/namespaces`, chart `networkpolicy.yaml` |
| | Only ClusterIP in app namespaces (no WAF bypass) | Kyverno `restrict-service-types` |
| | Ingress accepts traffic only from the WAF | ingress `allow-waf-only` Policy |
| **2. Secure configuration** | CIS-baselined template + Ansible baseline (sysctl, modules, SSH, banner) | `roles/baseline` |
| | Kubernetes hardening (audit, encryption, profiling off, TLS ciphers, kubelet) | `roles/kubernetes_control_plane/templates/kubeadm-config.yaml.j2` |
| | Drift detection nightly | `playbooks/drift-check.yml`, CI `drift:check` |
| **3./4. Protect data at rest and in transit** | TLS 1.2+ everywhere: F5 → ingress (re-encrypt), apps → Postgres (`verify-full`), Patroni/etcd mTLS, Vault, SPA | various |
| | K8s Secrets encrypted at rest (secretbox, key from Vault) | `encryption-config.yaml.j2` |
| | Backups encrypted (pgBackRest AES-256), immutable off-site copy | `roles/patroni/templates/pgbackrest.conf.j2`, `modules/azure-dr/security.tf` |
| | Azure: encryption at host, private endpoints only, no public network access | `modules/azure-dr` |
| **5./6. Secure development, vulnerability management** | SAST (Semgrep + house rules), govulncheck, Trivy image/IaC, gitleaks; build fails on HIGH/CRITICAL | `.gitlab/ci/*.yml` |
| | Minimal images (distroless static, non-root, read-only root FS) | `apps/*/Dockerfile`, chart securityContext |
| | Monthly OS patching, emergency patching for critical CVEs | `playbooks/patch.yml` |
| | Supported components only (ingress-nginx retired → F5 NGINX IC) | design-decisions ADR 5 |
| **7. Restrict access (need to know)** | Human K8s access via OIDC groups only; app devs read-only, no secrets, no exec | `platform-config/base/security/rbac.yaml`, Kyverno `deny-exec-into-app-pods` |
| | Argo CD SSO only, no local admin, default read-only; AppProject `apps` can't create cluster-scoped resources | `gitops/platform/argocd`, `gitops/clusters/*/projects.yaml` |
| | Vault policies per workload (each app reads only its own DB role) | `modules/vault-config/policies` |
| | DB: per-service group roles, no PUBLIC connect, pg_hba per database | `roles/patroni` |
| **8. Identify and authenticate** | No shared static credentials: dynamic DB users (24 h), SSH certificates (30 min), CI via OIDC tokens | `modules/vault-config`, `ci/scripts/ssh-cert.sh`, `vault-login.sh` |
| | Admin users managed in code, exclusive authorized_keys, sudo with password + session logging | `roles/baseline/tasks/access.yml` |
| **10. Log and monitor** | K8s API audit (RequestResponse for writes and exec, Metadata for secrets) → SIEM | `files/audit-policy.yaml`, fluent-bit values |
| | auditd rules (identity, privilege, time, network, modules) immutable `-e 2` → SIEM over TLS | `roles/baseline/templates/audit.rules.j2` |
| | Vault audit device, pgaudit (DDL/role/write), ingress access logs → SIEM | vault-config, patroni params, fluent-bit |
| | Time sync (chrony to internal NTP) | `roles/baseline/tasks/time.yml` |
| **11. Test security regularly** | Policy unit tests in CI, monthly restore tests, DR drills | `tests/policy`, dr-bcp.md |
| **12. Change management** | Everything through Git and MRs; CODEOWNERS two-person rule for prod; protected environments; prod sync windows | `CODEOWNERS`, `.gitlab/ci`, `projects.yaml` |

## Secrets handling end to end

```
                 ┌───────────────────────── Vault (Raft x3, auto-unseal: Azure Key Vault HSM) ─────────────────────────┐
                 │  kv-dbp-<env>    database/        pki-int-dbp-<env>     transit/cosign-dbp     ssh-client-signer │
                 └──────┬─────────────────┬──────────────────┬────────────────────┬─────────────────────┬──────────┘
        k8s auth (ESO SA)│   k8s auth (per-app ESO SA)        │cert-manager / Ansible│ GitLab OIDC (protected refs only)
                         ▼                 ▼                  ▼                    ▼                     ▼
             ExternalSecret →      VaultDynamicSecret →     TLS certs          cosign sign          30-min SSH cert
             Secret (config)       Secret (24h DB user)   (30-day, auto-renew)  (key never leaves)   for Ansible/deploy
```

* **Nothing secret is in Git.** Placeholders are marked `REPLACE-...`. gitleaks scans the full history on every MR.
* **Bootstrap secrets:** the only credentials that can't come from Vault (the Key Vault service principal for unseal, the Vault recovery keys) belong to named key custodians and live in protected, masked CI variables or a physical safe.
* **Rotation:** dynamic DB users rotate every 12 hours (ESO refresh) with a 24-hour TTL. Vault rotates its own DB admin password after the first apply (`rotate-root`). Certificates last 30 days and renew at 10 days (Ansible) or 240 hours (cert-manager). The cosign key auto-rotates yearly.
* **Apps hold no Vault tokens.** A separate `<svc>-eso` service account authenticates to Vault, and app pods have `automountServiceAccountToken: false`.

## Software supply chain

1. Source: protected main branch, signed commits required, code-owner approval.
2. Build: rootless BuildKit with provenance attestation (SLSA build level 2 style) and pinned base images from the Harbor proxy cache.
3. Verify: Trivy (with an expiring ignore list), SBOM generated and kept for a year as audit evidence.
4. Sign: cosign with the Vault Transit key, signature and SBOM attestation on the **digest**.
5. Admit: Kyverno `verifyImages` checks the signature and attestation, rewrites tags to digests (`mutateDigest`), and only allows Harbor/ACR registries.
6. Run: PSA `restricted`, non-root, read-only root FS, all capabilities dropped, seccomp `RuntimeDefault`.

## Audit evidence available on request

* Who changed what in infrastructure or apps: Git history, MR approvals, pipeline logs (GitLab).
* Who deployed what, when: Argo CD history, Rollouts AnalysisRuns (metrics that justified each promotion).
* Who accessed what: K8s audit log, Vault audit log, auditd, sudo I/O logs, pgaudit, all in the SIEM.
* What was running: SBOMs per image digest, Kyverno policy reports.
