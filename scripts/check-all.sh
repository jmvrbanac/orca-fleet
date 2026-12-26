#!/usr/bin/env bash
# Usage: scripts/check-all.sh
# Runs every offline check in order, prints one PASS/FAIL/SKIPPED line per check and a summary.
# Checks your fleet/ if it exists, else examples/ (set FLEET_DIR to choose).
# Exits non-zero if any check fails. Needs no tailnet, no root, no /etc/orca-fleet, no running fleet.
# check-fleet.sh runs against a throwaway fixture secrets dir (fake values, current uid as FLEET_UID).
# Image checks run only when docker is available and $ORCA_IMAGE (default orca-fleet/golden:latest) exists,
# and not when CHECK_ALL_SKIP_IMAGE=1 (update.sh sets it: it checks the image AFTER rebuilding it, and a stale image
# must not block the very rebuild that would fix it).
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo" || exit 1
img="${ORCA_IMAGE:-orca-fleet/golden:latest}"
tmp="$(mktemp -d)" || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM

pass=0; fail=0; skip=0
run() { # run <label> <cmd...>
  local label="$1"; shift
  if "$@" >"$tmp/out" 2>&1; then
    echo "PASS    $label"; pass=$((pass+1))
  else
    echo "FAIL    $label"; sed 's/^/        | /' "$tmp/out"; fail=$((fail+1))
  fi
}
skipped() { echo "SKIPPED $1 ($2)"; skip=$((skip+1)); }

run "check-acl.sh" "$repo/scripts/check-acl.sh"
run "check-ensure-image.sh" "$repo/scripts/check-ensure-image.sh"
run "check-update.sh" "$repo/scripts/check-update.sh"
run "check-init-fleet.sh" "$repo/scripts/check-init-fleet.sh"
run "check-setup-secrets.sh" "$repo/scripts/check-setup-secrets.sh"
run "check-preflight.sh" "$repo/scripts/check-preflight.sh"
run "check-setup-apparmor.sh" "$repo/scripts/check-setup-apparmor.sh"
run "check-gen-docker.sh" "$repo/scripts/check-gen-docker.sh"
run "check-gen-bashrc.sh" "$repo/scripts/check-gen-bashrc.sh"
run "check-gen-secrets.sh" "$repo/scripts/check-gen-secrets.sh"
run "check-gen-image.sh" "$repo/scripts/check-gen-image.sh"
run "check-prod-instructions.sh" "$repo/scripts/check-prod-instructions.sh"

# Fixture secrets: fake values, modes 600/700, owned by the current user (so the owner
# check passes without root; FLEET_UID is set to that uid for this run only).
fx="$tmp/secrets"; with_secrets=   # the first instance also gets the optional secrets/ directory
. "$repo/scripts/fleet-dir.sh"; resolve_fleet_dir || exit 1
for d in "$FLEET"/instances/*/; do
  [ -d "$d" ] || continue
  n="$(basename "$d")"
  mkdir -p "$fx/$n/ssh" && chmod 700 "$fx/$n/ssh"
  echo "TS_AUTHKEY=tskey-fake-not-real" >"$fx/$n/ts.env"
  echo "EXAMPLE_TOKEN=fake" >"$fx/$n/tokens.env"
  echo "fake key" >"$fx/$n/ssh/id_fake"
  chmod 600 "$fx/$n/ts.env" "$fx/$n/tokens.env" "$fx/$n/ssh/id_fake"
  if [ -z "$with_secrets" ]; then
    with_secrets=1
    mkdir "$fx/$n/secrets" && chmod 700 "$fx/$n/secrets"
    echo "fake secret" >"$fx/$n/secrets/fake" && chmod 600 "$fx/$n/secrets/fake"
  fi
done
if ! command -v docker >/dev/null 2>&1; then
  skipped "check-fleet.sh" "docker not installed"
elif ! command -v jq >/dev/null 2>&1; then
  skipped "check-fleet.sh" "jq not installed"
else
  run "check-fleet.sh (fixture secrets)" env FLEET_UID="$(id -u)" FLEET_SECRETS_DIR="$fx" "$repo/scripts/check-fleet.sh"
fi

if [ "${CHECK_ALL_SKIP_IMAGE:-}" = 1 ]; then
  skipped "check-image.sh" "CHECK_ALL_SKIP_IMAGE=1 (checked after the rebuild)"
  skipped "check-volumes.sh" "CHECK_ALL_SKIP_IMAGE=1 (checked after the rebuild)"
elif ! command -v docker >/dev/null 2>&1; then
  skipped "check-image.sh" "docker not installed"
  skipped "check-volumes.sh" "docker not installed"
elif ! docker image inspect "$img" >/dev/null 2>&1; then
  skipped "check-image.sh" "image $img not built; build it from image/ first"
  skipped "check-volumes.sh" "image $img not built"
else
  run "check-image.sh" "$repo/scripts/check-image.sh" "$img"
  run "check-volumes.sh" "$repo/scripts/check-volumes.sh" "$img"
fi

echo "---"
echo "Summary: $pass passed, $fail failed, $skip skipped"
[ "$fail" -eq 0 ] || { echo "RESULT: FAIL"; exit 1; }
if [ "$skip" -gt 0 ]; then echo "RESULT: OK ($skip skipped)"; else echo "RESULT: OK"; fi
