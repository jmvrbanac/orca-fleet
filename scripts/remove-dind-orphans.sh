#!/usr/bin/env bash
# Remove orphaned Docker sidecars: containers of THIS checkout's compose project whose service is named
# dind-<name> but is no longer in the generated compose.yaml (the instance's docker.env was deleted).
# `docker compose up` does not remove orphans, and a privileged dind-<name> must not linger. Only dind-*
# is touched (never ts-/orca-* or anything else). The <name>-docker volume is KEPT.
#   scripts/remove-dind-orphans.sh
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo" || exit 1
want="$(docker compose config --services 2>/dev/null)" || { echo "remove-dind-orphans: docker compose config failed" >&2; exit 1; }
proj="$(docker compose config --format json 2>/dev/null | jq -r '.name // empty')"
[ -n "$proj" ] || { echo "remove-dind-orphans: could not determine the compose project name" >&2; exit 1; }
# Match BOTH the project name and this checkout, so a second project run from the same directory (-p other)
# or another checkout is never touched.
list="$(docker ps -a --filter "label=com.docker.compose.project=$proj" \
          --filter "label=com.docker.compose.project.working_dir=$repo" \
          --format '{{.ID}} {{.Label "com.docker.compose.service"}}')" \
  || { echo "remove-dind-orphans: docker ps failed; cannot tell whether an orphaned Docker sidecar is running" >&2; exit 1; }
rc=0
while read -r id svc; do
  [ -n "$id" ] || continue
  case "$svc" in dind-*) ;; *) continue ;; esac
  grep -qxF "$svc" <<<"$want" && continue
  echo "remove-dind-orphans: removing orphaned $svc (no docker.env any more); volume ${svc#dind-}-docker is kept"
  docker rm -f "$id" >/dev/null || { echo "remove-dind-orphans: could not remove $svc" >&2; rc=1; }
done <<<"$list"
exit $rc
