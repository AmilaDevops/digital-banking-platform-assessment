#!/usr/bin/env bash
# Wait until Argo CD reports the app Synced + Healthy on the expected image
# tag. Uses a read-only Argo CD project token (no cluster credentials).
#   wait-for-argocd.sh <env> <app> <expected-tag>
set -euo pipefail

env="${1:?env}"; app="${2:?app}"; want="${3:?tag}"
server="argocd.${env}.dbp.bank.local"
timeout="${TIMEOUT:-1200}"
deadline=$(( $(date +%s) + timeout ))

while (( $(date +%s) < deadline )); do
  json="$(argocd app get "${app}" --server "${server}" --grpc-web --auth-token "${ARGOCD_RO_TOKEN}" -o json)"
  sync="$(jq -r '.status.sync.status' <<<"${json}")"
  health="$(jq -r '.status.health.status' <<<"${json}")"
  images="$(jq -r '.status.summary.images[]?' <<<"${json}")"

  echo "$(date -u +%T) sync=${sync} health=${health} images=${images//$'\n'/,}"

  if [[ "${health}" == "Degraded" ]]; then
    echo "rollout degraded - Argo Rollouts will have aborted the canary" >&2
    exit 1
  fi
  if [[ "${sync}" == "Synced" && "${health}" == "Healthy" ]] && grep -q ":${want}" <<<"${images}"; then
    echo "${app} is running ${want} in ${env}"
    exit 0
  fi
  sleep 20
done

echo "timed out waiting for ${app}:${want} in ${env}" >&2
exit 1
