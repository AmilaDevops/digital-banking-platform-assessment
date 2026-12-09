#!/usr/bin/env bash
# Sign the image (by digest, never by tag) and attach the SBOM as a signed
# attestation. The private key is a Vault Transit key that cannot be
# exported; cosign asks Vault to sign. Kyverno verifies both in-cluster.
set -euo pipefail

svc="${1:?service}"
: "${IMAGE_REF:?}" "${IMAGE_DIGEST:?}"

ref="${IMAGE_REF}@${IMAGE_DIGEST}"
export TRANSIT_SECRET_ENGINE_PATH=transit

cosign sign --yes --tlog-upload=false \
  --key "hashivault://cosign-dbp" \
  -a "gitlab.pipeline=${CI_PIPELINE_URL}" \
  -a "gitlab.commit=${CI_COMMIT_SHA}" \
  "${ref}"

cosign attest --yes --tlog-upload=false \
  --key "hashivault://cosign-dbp" \
  --type spdxjson \
  --predicate "sbom-${svc}.spdx.json" \
  "${ref}"

# Prove it verifies with the public key the cluster uses.
cosign verify --key ci/cosign.pub --insecure-ignore-tlog "${ref}" > /dev/null
echo "signed ${ref}"
