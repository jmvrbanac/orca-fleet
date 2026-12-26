#!/usr/bin/env bash
# Offline test of the fleet/ workflow in a throwaway copy of the repo: init-fleet creates fleet/ from
# examples/, refuses to overwrite it, the generator emits a ts-/orca- pair per instance (including a
# user-added one), --strict flags the placeholder, and the tracked tree is untouched.
set -u
unset FLEET_DIR  # the test builds its own throwaway fleet; an inherited FLEET_DIR (update.sh sets one) would point it at the real one
repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)" || exit 1; trap 'rm -rf "$tmp"' EXIT
export FLEET_SECRETS_DIR="$tmp/nosecrets"   # never read the host's /etc/orca-fleet
mkdir -p "$tmp/r" && cp -r "$repo/scripts" "$repo/examples" "$tmp/r/" && git -C "$tmp/r" init -q . && git -C "$tmp/r" add -A >/dev/null 2>&1 && git -C "$tmp/r" -c user.name=t -c user.email=t@t commit -qm x
r="$tmp/r"; fail=0; chk() { if ! eval "$2"; then echo "FAIL: $1" >&2; fail=1; fi; }
chk "init-fleet creates fleet/" '"$r/scripts/init-fleet.sh" >/dev/null && [ -f "$r/fleet/policy.hujson" ] && [ -f "$r/fleet/instances/work-prod-1/CLAUDE.md" ] && [ -s "$r/fleet/.init-from" ]'
chk "init-fleet ships docker.env.example inactive (no live docker.env)" '[ -f "$r/fleet/instances/work-dev-1/docker.env.example" ] && ! ls "$r"/fleet/instances/*/docker.env >/dev/null 2>&1'
chk "init-fleet refuses to overwrite" '! "$r/scripts/init-fleet.sh" >/dev/null 2>&1'
chk "strict ACL check fails on the placeholder" '! "$r/scripts/check-acl.sh" --strict >/dev/null 2>&1'
sed -i 's/you@example\.com/me@mail.test/g' "$r/fleet/policy.hujson"
chk "strict passes once edited" '"$r/scripts/check-acl.sh" --strict >/dev/null 2>&1'
mkdir "$r/fleet/instances/personal-two" && echo "x" >"$r/fleet/instances/personal-two/CLAUDE.md" && echo "TS_EXTRA_ARGS=--advertise-tags=tag:orca-personal" >"$r/fleet/instances/personal-two/tailscale.env"
"$r/scripts/gen-compose.sh" >/dev/null 2>"$tmp/err"
chk "generator emits the added instance" 'grep -q "^  ts-personal-two:" "$r/compose.yaml" && grep -q "^  orca-personal-two:" "$r/compose.yaml" && grep -q "^  personal-two-worktrees:" "$r/compose.yaml" && grep -q "./fleet/instances/personal-two/CLAUDE.md" "$r/compose.yaml"'
rm -rf "$r/fleet/instances/work-prod-1"
chk "prod-instructions check skips when no prod instance" '"$r/scripts/check-prod-instructions.sh" 2>&1 | grep -q SKIP'
mkdir "$r/fleet/instances/Bad_Name" && touch "$r/fleet/instances/Bad_Name/CLAUDE.md" "$r/fleet/instances/Bad_Name/tailscale.env"
chk "generator rejects a bad instance name" '! "$r/scripts/gen-compose.sh" >/dev/null 2>&1'
chk "tracked tree untouched" '[ -z "$(git -C "$r" status --porcelain | grep -v "^?? fleet/\|^?? compose.yaml")" ]'
[ $fail = 0 ] && echo "check-init-fleet: OK"; exit $fail
