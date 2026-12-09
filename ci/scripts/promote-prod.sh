#!/usr/bin/env bash
# Open a merge request promoting <service> <version> to production.
# The MR pins the digest that was tested in staging (not just the tag), so
# what reaches prod is byte-for-byte what was verified.
set -euo pipefail

svc="${1:?service}"; version="${2:?version}"
file="gitops/apps/${svc}/values-prod.yaml"
branch="promote/${svc}-${version}"

digest="$(crane digest "${HARBOR}/${HARBOR_PROJECT}/${svc}:${version}")"
cosign verify --key ci/cosign.pub --insecure-ignore-tlog "${HARBOR}/${HARBOR_PROJECT}/${svc}@${digest}" > /dev/null

git config user.name  "release-bot"
git config user.email "release-bot@bank.local"
git checkout -b "${branch}" "origin/${CI_DEFAULT_BRANCH}"

yq -i ".image.tag = \"${version}\" | .image.digest = \"${digest}\"" "${file}"
git add "${file}"
git commit -m "promote(${svc}): ${version} to production" -m "digest: ${digest}" -m "pipeline: ${CI_PIPELINE_URL}"
git push "https://release-bot:${RELEASE_BOT_TOKEN}@${CI_SERVER_HOST}/${CI_PROJECT_PATH}.git" "${branch}" \
  -o merge_request.create \
  -o merge_request.target="${CI_DEFAULT_BRANCH}" \
  -o merge_request.title="Promote ${svc} ${version} to production" \
  -o merge_request.label="promotion" \
  -o merge_request.label="needs-change-ticket" \
  -o merge_request.remove_source_branch
