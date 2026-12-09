#!/usr/bin/env bash
# Run a pgBackRest backup from exactly one node of the cluster.
# Timers fire on all three nodes; only the current *leader* proceeds. This
# follows the leader across failovers without anyone touching cron.
# (Backing up from a replica with backup-standby is a later optimisation; it
# needs pgBackRest-to-pgBackRest TLS between the nodes.)
set -euo pipefail

type="${1:?full|diff|incr}"
stanza="$(awk -F'[][]' '/^\[/{s=$2} END{print s}' /etc/pgbackrest/pgbackrest.conf)"

role="$(curl -s --cacert /etc/ssl/dbp/ca.crt "https://$(hostname -I | awk '{print $1}'):8008/patroni" \
        | python3 -c 'import sys,json; print(json.load(sys.stdin).get("role",""))')"

if [[ "${role}" != "primary" && "${role}" != "master" ]]; then
  echo "not the leader (${role:-unknown}), skipping"
  exit 0
fi

pgbackrest --stanza="${stanza}" --type="${type}" --repo=1 backup
if grep -q '^repo2-type' /etc/pgbackrest/pgbackrest.conf; then
  pgbackrest --stanza="${stanza}" --type="${type}" --repo=2 backup
fi

# Prove the newest backup is restorable at the file level.
pgbackrest --stanza="${stanza}" verify
