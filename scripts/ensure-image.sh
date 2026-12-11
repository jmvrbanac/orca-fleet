#!/usr/bin/env bash
# Ensures the image the fleet will run exists locally.
#   scripts/ensure-image.sh [--rebuild | --print-image]
# Image = $ORCA_IMAGE (env, else a line in ./.env), default orca-fleet/golden:latest (the base).
# - Base missing (or --rebuild, which also refreshes the debian base layers): built from image/Dockerfile.
#   Default (ORCA_IMAGE_SOURCE unset or =ghcr, env else a line in ./.env): the base is pulled from ghcr.io/jmvrbanac/orca-fleet:latest
#   (built and checked by the publish-image workflow) and tagged as the base instead; a failed pull is an error, never a silent local build.
#   ORCA_IMAGE_SOURCE=local builds it from image/Dockerfile instead (use this after editing image/, and in CI).
# - --print-image: print the image name the fleet will run and exit.
# - Custom image (ORCA_IMAGE set to something else): built FROM the base using the git-ignored
#   image/Dockerfile.custom when it is missing or on --rebuild; otherwise left alone.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
base="orca-fleet/golden:latest"
img="${ORCA_IMAGE:-}"
if [ -z "$img" ] && [ -f "$repo/.env" ]; then
  img="$(sed -n 's/^ORCA_IMAGE=//p' "$repo/.env" | tail -n1 | tr -d "\"'")"
fi
img="${img:-$base}"
src="${ORCA_IMAGE_SOURCE:-}"
if [ -z "$src" ] && [ -f "$repo/.env" ]; then
  src="$(sed -n 's/^ORCA_IMAGE_SOURCE=//p' "$repo/.env" | tail -n1 | tr -d "\"'")"
fi
remote="ghcr.io/jmvrbanac/orca-fleet:latest"
rebuild=0; [ "${1:-}" = "--rebuild" ] && rebuild=1
if [ "${1:-}" = "--print-image" ]; then echo "$img"; exit 0; fi
pull=""; [ "$rebuild" = 1 ] && pull="--pull"

have() { docker image inspect "$1" >/dev/null 2>&1; }

if [ "$rebuild" = 1 ] || ! have "$base"; then
  case "${src:-ghcr}" in
    local) echo "ensure-image: building base image $base" >&2
        docker build $pull -t "$base" "$repo/image" || exit 1 ;;
    ghcr) echo "ensure-image: pulling base image $remote" >&2
          docker pull "$remote" || { echo "ensure-image: pull of $remote failed (ORCA_IMAGE_SOURCE=ghcr); set ORCA_IMAGE_SOURCE=local to build locally" >&2; exit 1; }
          docker tag "$remote" "$base" || exit 1 ;;
    *) echo "ensure-image: ORCA_IMAGE_SOURCE must be 'ghcr' (default) or 'local' (got '$src')" >&2; exit 2 ;;
  esac
fi
[ "$img" = "$base" ] && exit 0

if [ "$rebuild" = 1 ] || ! have "$img"; then
  if [ -f "$repo/image/Dockerfile.custom" ]; then
    echo "ensure-image: building custom image $img FROM $base" >&2
    docker build $pull -f "$repo/image/Dockerfile.custom" --build-arg "BASE=$base" -t "$img" "$repo/image" || exit 1
  else
    echo "ensure-image: ORCA_IMAGE=$img not found and image/Dockerfile.custom does not exist." >&2
    echo "  Copy image/Dockerfile.custom.example to image/Dockerfile.custom, or unset ORCA_IMAGE (docs/upgrade.md)." >&2
    exit 1
  fi
fi
