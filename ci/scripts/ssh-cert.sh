#!/usr/bin/env bash
# Generate a throwaway SSH key and have Vault's SSH CA sign it for 30 min.
# Hosts trust the CA (TrustedUserCAKeys), so there are no long-lived
# automation keys to leak or rotate.
#   ssh-cert.sh <env> <key-path> [principal]
set -euo pipefail
env="${1:?env}"; key="${2:?key path}"; principal="${3:-ansible}"
rm -f "${key}" "${key}.pub" "${key}-cert.pub"
ssh-keygen -q -t ed25519 -N '' -f "${key}" -C "ci-${CI_JOB_ID:-local}"
vault write -field=signed_key "ssh-client-signer-${env}/sign/${principal}" \
  public_key=@"${key}.pub" valid_principals="${principal}" ttl=30m > "${key}-cert.pub"
chmod 600 "${key}"
