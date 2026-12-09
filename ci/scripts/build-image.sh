#!/usr/bin/env bash
# Build and push a service image with rootless BuildKit.
#
# Tagging:
#   MR      -> harbor/dbp-mr/<svc>:mr-<iid>-<sha8>   (scratch project, 7d retention)
#   main    -> harbor/dbp/<svc>:main-<sha8>         (picked up by dev Image Updater)
#   release -> harbor/dbp/<svc>:X.Y.Z               (tag "<svc>/vX.Y.Z"; Harbor
#              tag immutability is on for X.Y.Z, so a release can't be overwritten)
#
# Writes image-<svc>.env with IMAGE_REF and IMAGE_DIGEST.
set -euo pipefail

svc="${1:?service}"
sha8="${CI_COMMIT_SHORT_SHA:0:8}"
version="0.0.0-${sha8}"
project="${HARBOR_PROJECT}"

if [[ "${CI_COMMIT_TAG:-}" =~ ^${svc}/v([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
  version="${BASH_REMATCH[1]}"
  tag="${version}"
elif [[ "${CI_COMMIT_TAG:-}" != "" ]]; then
  echo "tag ${CI_COMMIT_TAG} is not for ${svc}, skipping"
  : > "image-${svc}.env"
  exit 0
elif [[ "${CI_COMMIT_BRANCH:-}" == "${CI_DEFAULT_BRANCH:-main}" ]]; then
  tag="main-${sha8}"
else
  project="${HARBOR_SCRATCH_PROJECT}"
  tag="mr-${CI_MERGE_REQUEST_IID:-0}-${sha8}"
fi

image="${HARBOR}/${project}/${svc}"

# Registry credentials: Harbor robot account scoped to push on this project.
mkdir -p ~/.docker
printf '{"auths":{"%s":{"auth":"%s"}}}' "${HARBOR}" \
  "$(printf '%s:%s' "${HARBOR_ROBOT_USER}" "${HARBOR_ROBOT_TOKEN}" | base64 -w0)" > ~/.docker/config.json

buildctl-daemonless.sh build \
  --frontend dockerfile.v0 \
  --local context="apps/${svc}" \
  --local dockerfile="apps/${svc}" \
  --opt build-arg:VERSION="${version}" \
  --opt platform=linux/amd64 \
  --opt attest:provenance=mode=max \
  --import-cache type=registry,ref="${HARBOR}/${HARBOR_SCRATCH_PROJECT}/${svc}:buildcache" \
  --export-cache type=registry,ref="${HARBOR}/${HARBOR_SCRATCH_PROJECT}/${svc}:buildcache",mode=max \
  --output type=image,name="${image}:${tag}",push=true \
  --metadata-file metadata.json

digest="$(jq -r '."containerimage.digest"' metadata.json)"
[[ "${digest}" == sha256:* ]] || { echo "no digest in build metadata" >&2; exit 1; }

cat > "image-${svc}.env" <<ENV
IMAGE_REF=${image}
IMAGE_TAG=${tag}
IMAGE_DIGEST=${digest}
ENV
echo "pushed ${image}:${tag}@${digest}"
