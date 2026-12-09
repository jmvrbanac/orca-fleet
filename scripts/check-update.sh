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
want=""; for d in "$FLEET"/instances/*/; do [ -d "$d" ] && want="$want ts-$(basename "$d")"; done
chk "pulls every ts- sidecar of the fleet" 'grep -qF "docker compose pull$want" <<<"$out"'
chk "never runs down" '! grep -v "^ *#" "$repo/scripts/update.sh" | grep -qE "compose down|down +(-v|--volumes)"'
chk "--no-pull skips git pull" '! "$repo/scripts/update.sh" --dry-run --no-pull 2>&1 | grep -q "git pull"'
chk "unknown option rejected" '! "$repo/scripts/update.sh" --bogus >/dev/null 2>&1'
[ $fail = 0 ] && echo "check-update: OK"; exit $fail
