#!/usr/bin/env bash
set -euo pipefail

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/cache"

source_label="org.opencontainers.image.source=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY"
revision_label="org.opencontainers.image.revision=$GITHUB_SHA"
docker build --pull --label "$source_label" --label "$revision_label" -t meditrack-frontend .
docker build --pull --label "$source_label" --label "$revision_label" -t meditrack-backend backend

failed=0
for service in frontend backend; do
  printf '\nScanning %s\n' "$service"
  docker save "meditrack-$service" --output "$scratch/image.tar"
  docker run --rm --user "$(id -u):$(id -g)" \
    -v "$scratch/cache:/trivy-cache" \
    -v "$scratch/image.tar:/image.tar:ro" \
    aquasec/trivy:0.77.0 --cache-dir /trivy-cache image --input /image.tar \
    --scanners vuln --severity HIGH,CRITICAL --exit-code 1 --timeout 10m || failed=1
done
exit "$failed"
