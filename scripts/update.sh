#!/usr/bin/env bash
# Update the fleet to the latest repo version and image, keeping every instance's state.
#   scripts/update.sh [--no-pull] [--dry-run]
# Steps: git pull --ff-only; offline checks (image checks run after the rebuild instead); refresh sidecar images (ts-, plus dind- for Docker instances);
# rebuild the base (and your custom image) with fresh debian layers; check-image.sh; recreate the containers.
# State lives in named volumes and survives recreation. This script never runs `down -v`.
# --no-pull  skip git pull (you already updated the checkout)
# --dry-run  print the steps without running anything
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo" || exit 1
. "$repo/scripts/fleet-dir.sh"
pull=1; dry=0
for a in "$@"; do
  case "$a" in
    --no-pull) pull=0 ;;
    --dry-run) dry=1 ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "update.sh: unknown option $a" >&2; exit 2 ;;
  esac
done

step() { # step <label> <cmd...>
  local label="$1"; shift
  echo "==> $label"
  [ "$dry" = 1 ] && { echo "    (dry run) $*"; return 0; }
  "$@" || { echo "update.sh: FAILED at: $label" >&2; exit 1; }
}

if [ "$pull" = 1 ]; then
  if [ "$dry" = 0 ] && ! git diff --quiet HEAD 2>/dev/null; then
    echo "update.sh: note: you have local changes; if the pull conflicts, commit or move them (see README 'Updating')." >&2
  fi
  before="$(git rev-parse HEAD 2>/dev/null)"
  step "git pull --ff-only" git pull --ff-only
  if [ "$dry" = 0 ] && [ "$before" != "$(git rev-parse HEAD)" ]; then
    echo "--- changes pulled:"; git log --oneline "$before..HEAD"
  fi
fi
# Your fleet/ is a copy of examples/ taken at init time: tell the user what upstream changed there since.
if [ "$dry" = 0 ] && [ -f fleet/.init-from ]; then
  from="$(cat fleet/.init-from)"
  if git cat-file -e "$from^{commit}" 2>/dev/null && ! git diff --quiet "$from" HEAD -- examples/ 2>/dev/null; then
    echo "--- examples/ changed upstream since you ran init-fleet.sh. Review and merge what you want into fleet/:"
    git diff --stat "$from" HEAD -- examples/
    echo "    (full diff: git diff ${from:0:7} HEAD -- examples/)"
  fi
fi
if [ "$dry" = 1 ]; then resolve_fleet_dir || exit 1; else require_real_fleet || exit 1; fi

step "offline checks" env FLEET_DIR="$FLEET" CHECK_ALL_SKIP_IMAGE=1 scripts/check-all.sh
step "generate compose.yaml" scripts/gen-compose.sh --fleet "$FLEET" --out "$(if [ "$dry" = 1 ]; then echo /dev/null; else echo "$repo/compose.yaml"; fi)"
# Sidecars: ts-<name> for every instance, plus the Docker sidecar dind-<name> where instances/<name>/docker.env exists.
sidecars=""; for d in "$FLEET"/instances/*/; do
  [ -d "$d" ] || continue; n="$(basename "$d")"
  sidecars="$sidecars ts-$n"; [ -f "$d/docker.env" ] && sidecars="$sidecars dind-$n"
done
# shellcheck disable=SC2086
step "refresh sidecar images" docker compose pull $sidecars
step "rebuild image (fresh base layers)" scripts/ensure-image.sh --rebuild
# Every image in use (default first, then distinct per-instance images) is checked, not just the default.
if [ "$dry" = 1 ]; then echo "    images: <resolved images>"; fi
step "check image has no baked-in secrets or state" bash -c 'imgs=$(scripts/ensure-image.sh --print-images) || exit 1; [ -n "$imgs" ] || exit 1; for i in $imgs; do scripts/check-image.sh "$i" || exit 1; done'
step "check image volumes and mountpoints" bash -c 'imgs=$(scripts/ensure-image.sh --print-images) || exit 1; [ -n "$imgs" ] || exit 1; for i in $imgs; do scripts/check-volumes.sh "$i" || exit 1; done'
# orca-<name> depends_on dind-<name> (service_healthy; check-fleet.sh asserts it), so compose recreates
# dind-<name> and waits for its daemon before it recreates orca-<name>. <name>-docker keeps the inner state.
step "recreate containers (volumes kept)" env FLEET_DIR="$FLEET" scripts/up.sh -d --force-recreate
echo "update.sh: done. Check: docker compose ps (all services healthy)."
