#!/usr/bin/env bash
# Print export statements for the provider credentials a stack needs, read
# from Vault with the job's short-lived token. Never echo the values.
#   eval "$(ci/scripts/tf-credentials.sh onprem prod)"
set -euo pipefail
stack="${1:?stack}"; env="${2:?env}"
kv="kv-dbp-${env}"

case "${stack}" in
  onprem)
    printf 'export VSPHERE_USER=%q\n'     "$(vault kv get -field=username "${kv}/terraform/vsphere")"
    printf 'export VSPHERE_PASSWORD=%q\n' "$(vault kv get -field=password "${kv}/terraform/vsphere")"
    ;;
  azure-dr)
    # Azure: workload identity federation with the GitLab OIDC token, no secret.
    echo 'export ARM_USE_OIDC=true'
    # shellcheck disable=SC2016  # expanded by the caller's eval, not here
    echo 'export ARM_OIDC_TOKEN="${AZURE_ID_TOKEN}"'
    printf 'export TF_VAR_vpn_shared_key=%q\n' "$(vault kv get -field=psk "${kv}/terraform/azure-vpn")"
    ;;
  vault-config)
    printf 'export TF_VAR_postgres_vault_admin_password=%q\n' "$(vault kv get -field=vault_admin_password "${kv}/postgres/patroni")"
    ;;
esac
