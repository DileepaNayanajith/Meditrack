#!/usr/bin/env bash
set -euo pipefail
umask 077

repo=DileepaNayanajith/Meditrack
registry=ghcr.io/dileepanayanajith
state="$HOME/.local/state/meditrack"
env_file="$HOME/.config/meditrack/lab.env"
mkdir -p "$state"
exec 9>"$state/deploy.lock"
flock -n 9 || { echo 'A Meditrack deployment is already running'; exit 1; }
[[ -r "$env_file" ]] || { echo "Missing deployment environment: $env_file"; exit 1; }
base=(docker compose -p meditrack --env-file "$env_file" -f compose.yaml)
release=("${base[@]}" -f compose.release.yaml)

apply_images() {
  local api_health
  export MEDITRACK_FRONTEND_IMAGE="$1" MEDITRACK_BACKEND_IMAGE="$2"
  "${release[@]}" config --quiet &&
  "${release[@]}" up -d --no-build --pull never --no-deps --wait --wait-timeout 150 backend frontend &&
  "${release[@]}" exec -T frontend wget -qO /dev/null http://127.0.0.1/ &&
  api_health="$("${release[@]}" exec -T frontend wget -qO- http://127.0.0.1/api/health)" &&
  jq -e '.status == "online" and .database == "connected"' <<<"$api_health" >/dev/null
}

restore_previous() {
  [[ -s "$state/previous.json" ]] || { echo 'No previous image pair has been recorded'; return 1; }
  apply_images "$(jq -er .frontend "$state/previous.json")" "$(jq -er .backend "$state/previous.json")"
}

if [[ "${1:-}" == rollback ]]; then
  restore_previous
  if [[ -s "$state/deployed" ]]; then mv "$state/deployed" "$state/failed"; fi
  echo 'Previous application images restored and healthy'
  exit 0
fi

sha="$(git rev-parse HEAD)"
if [[ "$(cat "$state/deployed" 2>/dev/null || true)" == "$sha" ]]; then
  echo "$sha is already deployed"
  exit 0
fi
if [[ "$(cat "$state/failed" 2>/dev/null || true)" == "$sha" ]]; then
  echo "$sha was rolled back. Review the failure before retrying."
  exit 1
fi

runs="$(gh api --method GET "repos/$repo/actions/workflows/ci.yml/runs" \
  -f branch=main -f head_sha="$sha" -f status=success -f per_page=10)"
run="$(jq -r '[.workflow_runs[] | select(.event == "push" or .event == "workflow_dispatch")][0].id // empty' <<<"$runs")"
if [[ -z "$run" ]]; then
  echo "No successful main CI release for $sha yet"
  exit 0
fi
artifact="$(gh api "repos/$repo/actions/runs/$run/artifacts" |
  jq -r '[.artifacts[] | select(.name == "meditrack-release" and (.expired | not))][0].id // empty')"
if [[ -z "$artifact" ]]; then
  echo "No eligible release manifest for CI run $run"
  exit 0
fi

azure_pipeline='https://dev.azure.com/dileepanayanajith3800265/c893b414-7600-4f5c-8003-629c905d26eb/_build/results?buildId='
if ! checks="$(GH_TOKEN="$GHCR_PULL_TOKEN" gh api --method GET "repos/$repo/commits/$sha/check-runs" \
  -f check_name=DileepaNayanajith.Meditrack -f filter=latest)"; then
  echo 'Could not read Azure CI checks from GitHub. Verify the Jenkins GHCR classic token can access the public repository checks.' >&2
  exit 1
fi
azure_run="$(jq -er --arg sha "$sha" --arg url "$azure_pipeline" '
  [.check_runs[] | select(.app.slug == "azure-pipelines" and
     .name == "DileepaNayanajith.Meditrack" and .head_sha == $sha and
     .status == "completed" and .conclusion == "success" and
     (.details_url | startswith($url)) and
     (.details_url | ltrimstr($url) | test("^[0-9]+$")))]
  | .[0].details_url // ""
' <<<"$checks")"
if [[ -z "$azure_run" ]]; then
  echo "Waiting for successful Azure CI for $sha"
  exit 0
fi

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/docker"
gh run download "$run" --repo "$repo" --name meditrack-release --dir "$scratch"
manifest="$scratch/release.json"
[[ "$(jq -er .sha "$manifest")" == "$sha" ]]
frontend="$(jq -er .frontend "$manifest")"
backend="$(jq -er .backend "$manifest")"
if [[ "$frontend" == docker.io/dileepanayanajith/meditrack-frontend@sha256:* ]]; then
  registry=docker.io/dileepanayanajith
fi
for service in frontend backend; do
  reference="${!service}"
  prefix="$registry/meditrack-$service@sha256:"
  [[ "$reference" == "$prefix"* ]]
  [[ "${reference#"$prefix"}" =~ ^[a-f0-9]{64}$ ]]
done

host="${DOCKER_HOST:-}"
if [[ -z "$host" ]]; then host="$(docker context inspect --format '{{.Endpoints.docker.Host}}' "$(docker context show)")"; fi
registry_docker=(docker --config "$scratch/docker" --host "$host")
if [[ "$registry" == ghcr.io/* ]]; then
  printf '%s' "$GHCR_PULL_TOKEN" | "${registry_docker[@]}" login ghcr.io -u "$GHCR_USER" --password-stdin
fi
unset GHCR_PULL_TOKEN GH_TOKEN
"${registry_docker[@]}" pull "$frontend"
"${registry_docker[@]}" pull "$backend"
if [[ "$registry" == ghcr.io/* ]]; then
  "${registry_docker[@]}" logout ghcr.io >/dev/null
fi
for image in "$frontend" "$backend"; do
  [[ "$(docker inspect --type image --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$image")" == "$sha" ]]
done

main_sha="$(git ls-remote --exit-code "https://github.com/$repo.git" refs/heads/main | cut -f1)"
if [[ "$main_sha" != "$sha" ]]; then
  echo "Main advanced past $sha. Waiting for the next checkout."
  exit 0
fi

mysql_id="$("${base[@]}" ps -q mysql)"
[[ -n "$mysql_id" && "$(docker inspect --format '{{.State.Health.Status}}' "$mysql_id")" == healthy ]] || {
  echo 'The existing MySQL container must be healthy before deploying'
  exit 1
}

for service in frontend backend; do
  container="$("${base[@]}" ps -q "$service")"
  [[ -n "$container" ]] || { echo "Cannot capture a rollback image for $service"; exit 1; }
  image_id="$(docker inspect --format '{{.Image}}' "$container")"
  snapshot="meditrack-rollback-$service:${image_id#sha256:}"
  docker tag "$image_id" "$snapshot"
  printf '%s\n' "$snapshot" > "$scratch/$service-previous"
done
jq -n --arg frontend "$(cat "$scratch/frontend-previous")" --arg backend "$(cat "$scratch/backend-previous")" \
  '{frontend: $frontend, backend: $backend}' > "$state/previous.tmp"
mv "$state/previous.tmp" "$state/previous.json"

if apply_images "$frontend" "$backend"; then
  printf '%s\n' "$sha" > "$state/deployed.tmp"
  mv "$state/deployed.tmp" "$state/deployed"
  echo "Deployed $sha from GitHub Actions run $run after Azure CI ($azure_run). Frontend and API health verified"
else
  printf '%s\n' "$sha" > "$state/failed"
  if restore_previous; then echo "Rolled back $sha to the previous healthy image pair"; else echo 'Automatic rollback failed'; fi
  exit 1
fi
