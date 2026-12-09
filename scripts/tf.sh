#!/usr/bin/env bash
# Thin wrapper so every run (local or CI) uses the right backend + var file.
#   ./scripts/tf.sh <stack> <env> <terraform args...>
#   ./scripts/tf.sh onprem staging plan -out=tfplan
set -euo pipefail

stack="${1:?stack (onprem|azure-dr)}"
env="${2:?env (dev|staging|prod)}"
shift 2

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
stack_dir="${root}/terraform/stacks/${stack}"
env_dir="${root}/terraform/environments/${env}"

[[ -d "${stack_dir}" ]] || { echo "unknown stack: ${stack}" >&2; exit 1; }
[[ -f "${env_dir}/${stack}.tfvars" ]] || { echo "no ${stack}.tfvars for ${env}" >&2; exit 1; }

cd "${stack_dir}"

# Re-init when switching envs; -reconfigure avoids accidentally migrating
# state from one env's backend to another.
terraform init -input=false -reconfigure \
  -backend-config="${env_dir}/${stack}.backend.hcl" >/dev/null

# Applying a saved plan must not get -var-file (terraform rejects it).
saved_plan=false
for a in "$@"; do [[ -f "${a}" ]] && saved_plan=true; done

case "${1:-plan}" in
  apply)
    shift
    if ${saved_plan}; then
      terraform apply -input=false "$@"
    else
      terraform apply -input=false -var-file="${env_dir}/${stack}.tfvars" "$@"
    fi
    ;;
  plan|destroy|import|refresh|console)
    cmd="$1"; shift || true
    terraform "${cmd}" -input=false -var-file="${env_dir}/${stack}.tfvars" "$@"
    ;;
  *)
    terraform "$@"
    ;;
esac
