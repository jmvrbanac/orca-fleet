#!/usr/bin/env bash
# Offline test: update.sh --dry-run lists the steps in order, never runs `down -v`, rejects bad options.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
fail=0; chk() { if ! eval "$2"; then echo "FAIL: $1" >&2; fail=1; fi; }
out="$("$repo/scripts/update.sh" --dry-run 2>&1)"
chk "dry run exits 0" '"$repo/scripts/update.sh" --dry-run >/dev/null 2>&1'
order="$(grep '^==>' <<<"$out" | sed 's/==> //' | tr '\n' '|')"
chk "steps in order" '[ "$order" = "git pull --ff-only|offline checks|generate compose.yaml|refresh sidecar images|rebuild image (fresh base layers)|check image has no baked-in secrets or state|check image volumes and mountpoints|recreate containers (volumes kept)|" ]'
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
chk "check steps loop over --print-images" 'grep -F "(dry run)" <<<"$out" | grep -F "check-image.sh" | grep -qF -- "--print-images" && grep -F "(dry run)" <<<"$out" | grep -F "check-volumes.sh" | grep -qF -- "--print-images"'
chk "dry run shows the resolved images" 'grep -qF "<resolved images>" <<<"$out"'
chk "check steps fail closed when no image resolves" '[ "$(grep -F "(dry run)" <<<"$out" | grep -F "check-" | grep -cF "[ -n \"\$imgs\" ] || exit 1")" = 2 ]'
chk "never runs down" '! grep -v "^ *#" "$repo/scripts/update.sh" | grep -qE "compose down|down +(-v|--volumes)"'
chk "--no-pull skips git pull" '! "$repo/scripts/update.sh" --dry-run --no-pull 2>&1 | grep -q "git pull"'
chk "unknown option rejected" '! "$repo/scripts/update.sh" --bogus >/dev/null 2>&1'
# A stale image must not block update.sh's own rebuild: the offline step skips image checks, check-all honours that.
chk "offline checks skip the (stale) image checks" 'grep -qF "(dry run) env FLEET_DIR=" <<<"$out" && grep -F "(dry run) env FLEET_DIR=" <<<"$out" | grep -qF "CHECK_ALL_SKIP_IMAGE=1 scripts/check-all.sh"'
chk "check-all honours CHECK_ALL_SKIP_IMAGE=1 before running the image checks" 'awk "/CHECK_ALL_SKIP_IMAGE/{s=NR} /run \"check-image.sh\"/{r=NR} END{exit !(s && r && s<r)}" "$repo/scripts/check-all.sh"'
# --- I-2: up.sh/update.sh remove an orphaned dind-<name> (docker.env deleted); stub docker, nothing real runs ---
mkdir "$tmp/bin"; cat >"$tmp/bin/docker" <<'EOS'
#!/bin/sh
echo "$@" >>"$STUB_LOG"
case "$1 $2" in
  "compose config") case "$*" in *--format*) printf '{"name":"orca-fleet"}\n' ;; *) printf 'ts-alpha\norca-alpha\ndind-alpha\nts-beta\norca-beta\n' ;; esac ;;
  "ps -a")
    [ -n "${STUB_PS_FAIL:-}" ] && exit 1
    # Containers of THIS project and checkout only when BOTH labels are asked for; otherwise a foreign project's
    # dind-gamma (same working dir, other project, or another checkout) leaks into the list.
    case "$*" in
      *"label=com.docker.compose.project=orca-fleet"*"label=com.docker.compose.project.working_dir="*) ;;
      *) printf 'id-foreign dind-gamma\n' ;;
    esac
    printf 'id-ts-beta ts-beta\nid-orca-beta orca-beta\nid-dind-alpha dind-alpha\nid-dind-beta dind-beta\nid-run orca-work-run-1\n' ;;
esac
exit 0
EOS
chmod +x "$tmp/bin/docker"; export STUB_LOG="$tmp/orph.log"; : >"$STUB_LOG"
chk "orphan: removes only dind-beta (no docker.env any more)" 'PATH="$tmp/bin:$PATH" "$repo/scripts/remove-dind-orphans.sh" >"$tmp/orph.out" 2>&1 && grep -qx "rm -f id-dind-beta" "$STUB_LOG" && [ "$(grep -c "^rm " "$STUB_LOG")" = 1 ] && grep -q "volume beta-docker is kept" "$tmp/orph.out"'
chk "orphan: never removes a foreign project's dind (filters on project AND working dir)" '! grep -q "id-dind-gamma\|id-foreign" "$STUB_LOG" && grep -q "^ps -a .*label=com.docker.compose.project=orca-fleet" "$STUB_LOG" && grep -q "^ps -a .*label=com.docker.compose.project.working_dir=$repo" "$STUB_LOG"'
chk "orphan: a failing docker ps is an error, not a silent no-op" '! STUB_PS_FAIL=1 PATH="$tmp/bin:$PATH" "$repo/scripts/remove-dind-orphans.sh" >"$tmp/orph2.out" 2>&1 && grep -q "docker ps failed" "$tmp/orph2.out"'
chk "orphan: never removes volumes" '! grep -qE "volume|down|-v" "$STUB_LOG"'
chk "up.sh runs the orphan removal before compose up" 'awk "/remove-dind-orphans/{r=NR} /exec docker compose up/{u=NR} END{exit !(r && u && r<u)}" "$repo/scripts/up.sh"'
[ $fail = 0 ] && echo "check-update: OK"; exit $fail
