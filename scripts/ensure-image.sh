#!/usr/bin/env bash
# Ensures the image the fleet will run exists locally.
#   scripts/ensure-image.sh [--rebuild | --print-image]
# Image = $ORCA_IMAGE (env, else a line in ./.env), default orca-fleet/golden:latest (the base).
# - Base missing (or --rebuild, which also refreshes the debian base layers): built from image/Dockerfile.
#   Default (ORCA_IMAGE_SOURCE unset or =ghcr, env else a line in ./.env): the base is pulled from ghcr.io/jmvrbanac/orca-fleet:latest
#   (built and checked by the publish-image workflow) and tagged as the base instead; a failed pull is an error, never a silent local build.
#   ORCA_IMAGE_SOURCE=local builds it from image/Dockerfile instead (use this after editing image/, and in CI).
# - --print-image: print the image name the fleet will run and exit.
# - --print-images: print every image in use (default image first, then the distinct images named in instance
#   `image` files, sorted) and exit. The default run (and --rebuild) ensures all of them:
#   orca-fleet/dev:latest is pulled from ghcr.io/jmvrbanac/orca-fleet-dev:latest or built from image/Dockerfile.dev
#   (ORCA_IMAGE_SOURCE=local), only when an instance names it; any other instance image must already exist locally.
# - Custom image (ORCA_IMAGE set to something else): built FROM the base using the git-ignored
#   image/Dockerfile.custom when it is missing or on --rebuild; otherwise left alone.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
. "$repo/scripts/fleet-dir.sh"
. "$repo/scripts/image-ref.sh"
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
dev="orca-fleet/dev:latest"
remote_dev="ghcr.io/jmvrbanac/orca-fleet-dev:latest"
if [ "${1:-}" = "--print-image" ]; then echo "$img"; exit 0; fi

# Default image first, then distinct instance images (sorted). A missing fleet dir yields the default only.
fleet_images() {
  echo "$img"
  resolve_fleet_dir 2>/dev/null || return 0
  local f v
  for f in "$FLEET"/instances/*/image; do
    [ -f "$f" ] || continue
    v="$(read_image_ref "$f" 2>/dev/null)" || continue
    echo "$v"
  done | sort -u | grep -vxF -- "$img"
  return 0
}
if [ "${1:-}" = "--print-images" ]; then fleet_images; exit 0; fi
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
ensure_dev() {
  case "${src:-ghcr}" in
    local) echo "ensure-image: building dev image $dev FROM $base" >&2
           docker build -f "$repo/image/Dockerfile.dev" --build-arg "BASE=$base" -t "$dev" "$repo/image" || exit 1 ;;
    *) echo "ensure-image: pulling dev image $remote_dev" >&2
       docker pull "$remote_dev" || { echo "ensure-image: pull of $remote_dev failed (ORCA_IMAGE_SOURCE=ghcr); set ORCA_IMAGE_SOURCE=local to build locally" >&2; exit 1; }
       docker tag "$remote_dev" "$dev" || exit 1 ;;
  esac
}

while IFS= read -r want; do
  [ "$want" = "$base" ] && continue
  if [ "$want" = "$dev" ]; then
    if [ "$rebuild" = 1 ] || ! have "$dev"; then ensure_dev; fi
  elif [ "$want" = "$img" ]; then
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
  elif ! have "$want"; then
    echo "ensure-image: instance image $want not found locally; load or build it yourself (docs/upgrade.md)." >&2
    exit 1
  fi
done < <(fleet_images)
exit 0
