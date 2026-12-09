# Runbook: SLO error-budget burn

**Alerts:** `<Service>ErrorBudgetFastBurn` (page), `<Service>ErrorBudgetSlowBurn` (ticket), `<Service>HighLatency` (page).

Fast burn = at this rate the 30-day budget (0.1%) is gone in ~2 days.

1. **Was there a release in the last hour?**
   `kubectl argo rollouts get rollout <svc> -n <ns>`; if a canary is in progress, abort it:
   `kubectl argo rollouts abort <svc> -n <ns>` (the analysis normally does this on its own; if it didn't, the thresholds need tuning - note it in the postmortem).
   If the bad version is already 100%, revert the values-prod MR (Git is the source of truth) or `kubectl argo rollouts undo`.
2. **Which route / code?** Grafana > service dashboard, or
   `sum by (route, code) (rate(http_requests_total{service="<svc>",code=~"5.."}[5m]))`.
3. **Dependency?** Check `HAProxyPostgresBackendDown`, `PatroniNoLeader`, `VaultNoActiveNode`, ingress health, and for payments the accounts-service SLO.
4. **Capacity?** HPA at max? `NodePoolCapacityLow`? Scale the pool (Terraform count + Ansible) or raise HPA max.
5. **Abuse?** 429s rising together with 5xx: look at ingress access logs in Loki by client IP; coordinate with the security team on WAF rules.

Every page gets a short postmortem; budget exhaustion freezes non-urgent releases for that service until it recovers.
