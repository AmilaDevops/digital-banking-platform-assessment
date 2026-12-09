# Runbook: monthly patching

Scheduled pipeline `patch:monthly` (manual start, per env: dev → staging (soak 3 days) → prod in the Sunday window).

What `ansible/playbooks/patch.yml` does, in order, one node at a time:

| Tier | Before | After |
|---|---|---|
| Vault | step-down if active | wait unsealed + in raft |
| Patroni | switchover if leader, wait for healthy replica role | wait streaming with lag < 1 MB |
| HAProxy | (VIP moves on its own) | - |
| Kubernetes | `kubectl drain` (PDB-aware, fails rather than violate a PDB) | wait Ready, uncordon, 60 s settle |
| SPA web | (VIP moves on its own) | - |

Held packages (kubelet/kubeadm/kubectl, containerd, vault) are **not** upgraded here. Those are explicit version bumps in `group_vars` / role defaults, reviewed as normal changes.

If a drain hangs: check `kubectl get pdb -A`. A PDB at 0 allowed disruptions usually means pods are not Ready; fix that instead of forcing the drain.

Emergency (critical CVE): same playbook with `--limit` on the affected group, outside the window with an emergency change.
