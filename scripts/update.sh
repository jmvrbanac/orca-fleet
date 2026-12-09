#!/usr/bin/env bash
# Update the fleet to the latest repo version and image, keeping every instance's state.
#   scripts/update.sh [--no-pull] [--dry-run]
# Steps: git pull --ff-only; offline checks; refresh sidecar images; rebuild the base (and your
# custom image) with fresh debian layers; check-image.sh on the result; recreate the containers.
# State lives in named volumes and survives recreation. This script never runs `down -v`.
# --no-pull  skip git pull (you already updated the checkout)
# --dry-run  print the steps without running anything
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo" || exit 1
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

step "offline checks" scripts/check-all.sh
ts_services="$(grep -oE '^  ts-[a-z0-9-]+:' compose.yaml | tr -d ' :' | tr '\n' ' ')"
# shellcheck disable=SC2086
step "refresh sidecar images" docker compose pull $ts_services
step "rebuild image (fresh base layers)" scripts/ensure-image.sh --rebuild
if [ "$dry" = 1 ]; then img="<resolved image>"; else img="$(scripts/ensure-image.sh --print-image)"; fi
step "check image has no baked-in secrets or state" scripts/check-image.sh "$img"
step "recreate containers (volumes kept)" scripts/up.sh -d --force-recreate
echo "update.sh: done. Check: docker compose ps (all services healthy)."
