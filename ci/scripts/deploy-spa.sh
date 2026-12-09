#!/usr/bin/env bash
# Deploy (or roll back) the SPA on every web node of an environment.
#   deploy-spa.sh <env> <dist-dir>
#   deploy-spa.sh <env> --rollback
#
# Each release goes to /srv/spa/releases/<release-id>; "current" is a symlink
# switched with an atomic rename (ln -s + mv -T), so a request never sees a
# half-copied tree. Nodes are done one at a time behind the keepalived VIP and
# health-checked before moving on. Last 5 releases are kept for rollback.
set -euo pipefail

env="${1:?env}"; src="${2:?dist dir or --rollback}"
inv="ansible/inventories/${env}/hosts.yml"
root=/srv/spa
release="$(date -u +%Y%m%d%H%M%S)-${CI_COMMIT_SHORT_SHA:-local}"

mapfile -t hosts < <(yq -r '.all.children.spa_web.hosts | to_entries[] | .value.ansible_host' "${inv}")
[[ ${#hosts[@]} -gt 0 ]] || { echo "no spa_web hosts for ${env}" >&2; exit 1; }

ssh_opts=(-o BatchMode=yes -o StrictHostKeyChecking=yes -i /tmp/spa-deploy-key)
ci/scripts/ssh-cert.sh "${env}" /tmp/spa-deploy-key spa-deploy

for h in "${hosts[@]}"; do
  echo "--- ${h}"
  if [[ "${src}" == "--rollback" ]]; then
    # shellcheck disable=SC2087  # root/release expand locally on purpose; \$ vars expand remotely
    ssh "${ssh_opts[@]}" "spa-deploy@${h}" bash -s <<REMOTE
set -euo pipefail
cd ${root}/releases
prev=\$(ls -1d */ | sort | tail -2 | head -1)
[[ -n "\${prev}" ]] || { echo "nothing to roll back to"; exit 1; }
ln -sfn "${root}/releases/\${prev%/}" ${root}/current.tmp && mv -Tf ${root}/current.tmp ${root}/current
echo "rolled back to \${prev}"
REMOTE
  else
    (cd "${src}" && sha256sum -c --quiet SHA256SUMS)
    rsync -a --delete -e "ssh ${ssh_opts[*]}" "${src}/" "spa-deploy@${h}:${root}/releases/${release}/"
    # shellcheck disable=SC2087  # root/release expand locally on purpose; \$ vars expand remotely
    ssh "${ssh_opts[@]}" "spa-deploy@${h}" bash -s <<REMOTE
set -euo pipefail
ln -sfn ${root}/releases/${release} ${root}/current.tmp && mv -Tf ${root}/current.tmp ${root}/current
ls -1dt ${root}/releases/*/ | tail -n +6 | xargs -r rm -rf
REMOTE
  fi
  # node certs are issued for the hostname; checking by IP here, hence -k
  curl -fsSk --retry 5 --retry-delay 2 "https://${h}/healthz" > /dev/null
  echo "${h} ok"
done
