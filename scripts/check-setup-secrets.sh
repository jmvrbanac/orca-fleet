#!/usr/bin/env bash
# Offline test of scripts/setup-secrets.sh in a throwaway fleet and secrets root (no sudo, no /etc):
# creates the layout with the right modes, is idempotent, keeps existing content while fixing modes,
# honours --dry-run, rejects bad instance names, and refuses to run without a fleet/ directory.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)" || exit 1; trap 'rm -rf "$tmp"' EXIT
s="$repo/scripts/setup-secrets.sh"
fleet="$tmp/fleet"; root="$tmp/secrets"
for n in a b-prod; do
  mkdir -p "$fleet/instances/$n"
  echo "TS_EXTRA_ARGS=--advertise-tags=tag:orca-$n" >"$fleet/instances/$n/tailscale.env"
done
export FLEET_DIR="$fleet" FLEET_SECRETS_DIR="$root" FLEET_UID="$(id -u)"
fail=0; chk() { if ! eval "$2"; then echo "FAIL: $1" >&2; fail=1; fi; }
mode() { stat -c '%a' "$1"; }

chk "dry-run creates nothing" '"$s" --dry-run >/dev/null 2>&1 && [ ! -e "$root" ]'
chk "creates the layout" '"$s" >"$tmp/out1" 2>&1 && for n in a b-prod; do [ "$(mode "$root/$n")" = 700 ] && [ "$(mode "$root/$n/ssh")" = 700 ] && [ "$(mode "$root/$n/ts.env")" = 600 ] && [ "$(mode "$root/$n/tokens.env")" = 600 ] || exit 1; done; [ "$(mode "$root")" = 700 ]'
chk "to-do names the tag and empty files" 'grep -q "tag:orca-a" "$tmp/out1" && grep -q "ts.env" "$tmp/out1" && grep -q "ssh" "$tmp/out1"'
chk "prod instance gets the credential checklist hint" 'grep -q "narrow-credentials" "$tmp/out1"'
chk "second run changes nothing" '"$s" >"$tmp/out2" 2>&1 && ! grep -qiE "^(created|fixed)" "$tmp/out2"'

echo "TS_AUTHKEY=tskey-keepme" >"$root/a/ts.env"; chmod 644 "$root/a/ts.env"
echo "fakekey" >"$root/a/ssh/id_x"; chmod 644 "$root/a/ssh/id_x"; chmod 755 "$root/a/ssh"
chk "fixes modes, keeps content" '"$s" >/dev/null 2>&1 && [ "$(mode "$root/a/ts.env")" = 600 ] && [ "$(cat "$root/a/ts.env")" = "TS_AUTHKEY=tskey-keepme" ] && [ "$(mode "$root/a/ssh/id_x")" = 600 ] && [ "$(mode "$root/a/ssh")" = 700 ] && [ "$(cat "$root/a/ssh/id_x")" = fakekey ]'
chk "to-do does not print secret contents" '! "$s" 2>&1 | grep -q "tskey-keepme"'

mkdir "$fleet/instances/Bad_Name"
chk "rejects a bad instance name" '! "$s" >/dev/null 2>&1 && [ ! -e "$root/Bad_Name" ]'
rmdir "$fleet/instances/Bad_Name"

chk "unknown option fails" '! "$s" --bogus >/dev/null 2>&1'

# no fleet/ directory: run a copy of the scripts in a repo with no fleet/ and no examples/
mkdir -p "$tmp/r" && cp -r "$repo/scripts" "$tmp/r/"
chk "refuses without a fleet directory" '! env -u FLEET_DIR "$tmp/r/scripts/setup-secrets.sh" >"$tmp/err" 2>&1 && grep -q "init-fleet" "$tmp/err"'

[ $fail = 0 ] && echo "check-setup-secrets: OK"; exit $fail
