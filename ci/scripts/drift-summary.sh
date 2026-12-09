#!/usr/bin/env bash
# Parse the PLAY RECAP of a --check run; exit 1 if any host would change.
set -euo pipefail
log="${1:?log file}"
drifted="$(awk '/PLAY RECAP/{r=1;next} r && /changed=[1-9]/{print $1}' "${log}" | sort -u)"
if [[ -n "${drifted}" ]]; then
  echo "Configuration drift detected on:"
  while read -r host; do printf '  - %s\n' "${host}"; done <<<"${drifted}"
  exit 1
fi
echo "No drift."
