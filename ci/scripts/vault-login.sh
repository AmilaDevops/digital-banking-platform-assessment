#!/usr/bin/env bash
# Exchange the GitLab job's OIDC token for a short-lived Vault token.
#   VAULT_TOKEN="$(ci/scripts/vault-login.sh ci-sign-prod)"
set -euo pipefail
role="${1:?vault role}"
: "${VAULT_ID_TOKEN:?job needs id_tokens: VAULT_ID_TOKEN}"
vault write -field=token auth/jwt-gitlab/login role="${role}" jwt="${VAULT_ID_TOKEN}"
