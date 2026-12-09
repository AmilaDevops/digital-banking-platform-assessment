#!/usr/bin/env bash
# Render everything Argo CD would deploy and validate it offline:
#   - app chart x {accounts,payments} x {dev,staging,prod,dr}
#   - platform-config kustomize overlays
#   - Argo CD cluster definitions
# Schemas for CRDs (Rollout, VirtualServerRoute, ExternalSecret, ...) come
# from the internal mirror of the datreeio CRDs catalog.
set -euo pipefail

out=rendered
rm -rf "${out}" && mkdir -p "${out}"
schemas=(
  -schema-location default
  -schema-location "${CRD_SCHEMA_MIRROR:-https://raw.githubusercontent.com/datreeio/CRDs-catalog/main}/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json"
)

for svc in accounts-service payments-service; do
  for env in dev staging prod dr; do
    helm template "${svc}" charts/backend-service \
      --namespace "${svc%-service}" \
      -f "gitops/apps/${svc}/values.yaml" \
      -f "gitops/apps/${svc}/values-${env}.yaml" > "${out}/${svc}-${env}.yaml"
  done
done

for env in dev staging prod dr; do
  kustomize build "gitops/platform-config/overlays/${env}" > "${out}/platform-config-${env}.yaml"
done

kubeconform -strict -summary -kubernetes-version 1.33.0 "${schemas[@]}" \
  "${out}"/*.yaml gitops/clusters/*/*.yaml
