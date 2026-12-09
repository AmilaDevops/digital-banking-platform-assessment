#!/usr/bin/env bash
# Take a raft snapshot on the active node only and ship it to the immutable
# DR storage container. Runs as the vault user with a token from AppRole
# (policy: sys/storage/raft/snapshot read only).
set -euo pipefail

export VAULT_ADDR="https://127.0.0.1:8200"
export VAULT_CACERT=/opt/vault/tls/ca.crt

# Only the active node answers 200 on /sys/health (standbys return 429).
code="$(curl -s -o /dev/null -w '%{http_code}' --cacert "${VAULT_CACERT}" "${VAULT_ADDR}/v1/sys/health")"
[[ "${code}" == "200" ]] || exit 0

VAULT_TOKEN="$(vault write -field=token auth/approle/login \
  role_id="${SNAPSHOT_ROLE_ID}" secret_id="${SNAPSHOT_SECRET_ID}")"
export VAULT_TOKEN

ts="$(date -u +%Y%m%dT%H%M%SZ)"
file="/opt/vault/snapshots/raft-${ts}.snap"
vault operator raft snapshot save "${file}"

# Upload with the node's managed identity / SAS (azcopy is installed with the
# baseline on vault nodes); keep 2 days locally for quick restores.
azcopy copy "${file}" "${SNAPSHOT_BLOB_URL}/$(hostname -s)/raft-${ts}.snap" --log-level=ERROR
find /opt/vault/snapshots -name 'raft-*.snap' -mtime +2 -delete
