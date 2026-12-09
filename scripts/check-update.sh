#!/usr/bin/env bash
# Offline test: update.sh --dry-run lists the steps in order, never runs `down -v`, rejects bad options.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
fail=0; chk() { if ! eval "$2"; then echo "FAIL: $1" >&2; fail=1; fi; }
out="$("$repo/scripts/update.sh" --dry-run 2>&1)"
chk "dry run exits 0" '"$repo/scripts/update.sh" --dry-run >/dev/null 2>&1'
order="$(grep '^==>' <<<"$out" | sed 's/==> //' | tr '\n' '|')"
chk "steps in order" '[ "$order" = "git pull --ff-only|offline checks|generate compose.yaml|refresh sidecar images|rebuild image (fresh base layers)|check image has no baked-in secrets or state|recreate containers (volumes kept)|" ]'
. "$repo/scripts/fleet-dir.sh"; resolve_fleet_dir || exit 1
# Expected sidecars derived from the fleet: ts-<name> for every instance, dind-<name> when it has docker.env
sidecars() { local d n w=""; for d in "$1"/instances/*/; do [ -d "$d" ] || continue; n="$(basename "$d")"
  w="$w ts-$n"; [ -f "$d/docker.env" ] && w="$w dind-$n"; done; echo "$w"; }
want="$(sidecars "$FLEET")"
chk "pulls every sidecar of the fleet" 'grep -qxF "    (dry run) docker compose pull$want" <<<"$out"'
# Docker fleet fixture: dind-<name> is pulled only for instances with docker.env
tmp="$(mktemp -d)" || exit 1; trap 'rm -rf "$tmp"' EXIT
for n in alpha beta gamma; do mkdir -p "$tmp/fleet/instances/$n"; echo "# $n" >"$tmp/fleet/instances/$n/CLAUDE.md"
  echo "TS_EXTRA_ARGS=--advertise-tags=tag:orca-work-dev" >"$tmp/fleet/instances/$n/tailscale.env"; done
: >"$tmp/fleet/instances/alpha/docker.env"; echo "DIND_CPUS=1" >"$tmp/fleet/instances/gamma/docker.env"
dout="$(FLEET_DIR="$tmp/fleet" "$repo/scripts/update.sh" --dry-run --no-pull 2>&1)"
chk "docker fleet: derivation matches" '[ "$(sidecars "$tmp/fleet")" = " ts-alpha dind-alpha ts-beta ts-gamma dind-gamma" ]'
chk "docker fleet: pulls ts- and dind- sidecars" 'grep -qxF "    (dry run) docker compose pull ts-alpha dind-alpha ts-beta ts-gamma dind-gamma" <<<"$dout"'
chk "docker fleet: no dind for an instance without docker.env" '! grep -q "dind-beta" <<<"$dout"'
chk "never runs down" '! grep -v "^ *#" "$repo/scripts/update.sh" | grep -qE "compose down|down +(-v|--volumes)"'
chk "--no-pull skips git pull" '! "$repo/scripts/update.sh" --dry-run --no-pull 2>&1 | grep -q "git pull"'
chk "unknown option rejected" '! "$repo/scripts/update.sh" --bogus >/dev/null 2>&1'
[ $fail = 0 ] && echo "check-update: OK"; exit $fail
