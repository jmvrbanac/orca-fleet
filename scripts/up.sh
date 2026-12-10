#!/usr/bin/env bash
# Documented entry point for starting the fleet: refuses to run `docker compose up`
# unless the host-secrets preflight and the strict ACL check (no placeholder login) pass, and builds the image if it is missing. Extra args go to `docker compose up`.
#   scripts/up.sh [-d] [service ...]
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
. "$repo/scripts/fleet-dir.sh"; require_real_fleet || exit 1
"$repo/scripts/gen-compose.sh" --fleet "$FLEET" || exit 1
export ORCA_FLEET_SECRETS="${FLEET_SECRETS_DIR:-${ORCA_FLEET_SECRETS:-/etc/orca-fleet}}"
# Image first: preflight's AppArmor probe (root-only profiles file) runs a throwaway container from $ORCA_IMAGE,
# which on a fresh host does not exist until built; probing without it is inconclusive and would only warn.
"$repo/scripts/ensure-image.sh" || { echo "up.sh: refusing to start; image unavailable" >&2; exit 1; }
FLEET_DIR="$FLEET" "$repo/scripts/preflight.sh" || { echo "up.sh: refusing to start; fix host secrets (see docs/host-secrets.md)" >&2; exit 1; }
FLEET_DIR="$FLEET" "$repo/scripts/check-acl.sh" --strict || { echo "up.sh: refusing to start; edit fleet/policy.hujson (see docs/acl.md)" >&2; exit 1; }
# `compose up` leaves an orphaned dind-<name> running after docker.env is deleted; remove it (dind-* only).
"$repo/scripts/remove-dind-orphans.sh" || { echo "up.sh: refusing to start; could not remove an orphaned Docker sidecar" >&2; exit 1; }
cd "$repo" && exec docker compose up "$@"
