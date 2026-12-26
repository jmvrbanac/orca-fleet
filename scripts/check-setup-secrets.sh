#!/usr/bin/env bash
# Offline test of scripts/setup-secrets.sh in a throwaway fleet and secrets root (no sudo, no /etc):
# creates the layout with the right modes, is idempotent, keeps existing content while fixing modes,
# honours --dry-run, rejects bad instance names, and refuses to run without a fleet/ directory.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)" || exit 1; trap 'rm -rf "$tmp"' EXIT
s="$repo/scripts/setup-secrets.sh"
fleet="$tmp/fleet"; root="$tmp/secrets"
# fake sudo: records any use and fails, so the test never prompts and we can assert sudo was not needed
mkdir "$tmp/bin" && printf '#!/bin/sh\necho "$@" >>"%s/sudo.log"\nexit 1\n' "$tmp" >"$tmp/bin/sudo" && chmod +x "$tmp/bin/sudo"
export PATH="$tmp/bin:$PATH"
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
chk "second run changes nothing" '"$s" >"$tmp/out2" 2>&1 && ! grep -qE "^(create|fixed):" "$tmp/out2"'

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

# --- review fixes ---
chmod 644 "$root/b-prod/ts.env"; "$s" --dry-run >"$tmp/dry" 2>&1; chmod 600 "$root/b-prod/ts.env"
chk "dry-run says 'would fix', not 'would fixed'" '! grep -q "would fixed" "$tmp/dry" && grep -q "would fix: " "$tmp/dry"'
# a non-secrets root (contains other stuff, like /etc) must be refused and left untouched
mkdir -p "$tmp/etc" && chmod 755 "$tmp/etc" && echo x >"$tmp/etc/passwd"
chk "refuses a root that is not a secrets dir, untouched" '! FLEET_SECRETS_DIR="$tmp/etc" "$s" >"$tmp/err" 2>&1 && [ "$(mode "$tmp/etc")" = 755 ] && [ ! -e "$tmp/etc/a" ] && grep -qi "secrets" "$tmp/err"'
chk "refuses / as the root" '! FLEET_SECRETS_DIR=/ "$s" >/dev/null 2>&1'
# symlinks are rejected, not followed
echo t >"$tmp/target"; chmod 644 "$tmp/target"; mv "$root/a/tokens.env" "$tmp/tokens.bak"; ln -s "$tmp/target" "$root/a/tokens.env"
chk "rejects a symlinked secret file, target untouched" '! "$s" >"$tmp/err" 2>&1 && [ "$(mode "$tmp/target")" = 644 ] && grep -qi "symlink" "$tmp/err"'
rm "$root/a/tokens.env"; mv "$tmp/tokens.bak" "$root/a/tokens.env"
# --- secrets/ directory ---
chk "creates an empty secrets/ at 700" '(for n in a b-prod; do [ -d "$root/$n/secrets" ] && [ "$(mode "$root/$n/secrets")" = 700 ] && [ -z "$(ls -A "$root/$n/secrets")" ] || exit 1; done)'
echo "keepme-secret" >"$root/a/secrets/kube"; chmod 644 "$root/a/secrets/kube"
chk "fixes a secrets file mode, keeps content" '"$s" >/dev/null 2>&1 && [ "$(mode "$root/a/secrets/kube")" = 600 ] && [ "$(cat "$root/a/secrets/kube")" = keepme-secret ]'
chk "run after fixing secrets changes nothing" '"$s" >"$tmp/out3" 2>&1 && ! grep -qE "^(create|fixed):" "$tmp/out3"'
mv "$root/a/secrets" "$tmp/secrets.bak"; mkdir "$tmp/linked"; chmod 755 "$tmp/linked"; ln -s "$tmp/linked" "$root/a/secrets"
chk "rejects a symlinked secrets dir, target untouched" '! "$s" >"$tmp/err" 2>&1 && [ "$(mode "$tmp/linked")" = 755 ] && grep -q "$root/a/secrets is a symlink" "$tmp/err"'
rm "$root/a/secrets"; mv "$tmp/secrets.bak" "$root/a/secrets"
# unreadable secrets/: --dry-run leaves mode 0 in place, so no root is needed (root can read it anyway)
if [ "$(id -u)" != 0 ]; then
  chmod 000 "$root/a/secrets"; "$s" --dry-run >"$tmp/dry" 2>&1; chmod 700 "$root/a/secrets"
  chk "to-do notes unreadable secrets/ was not checked" 'grep -q "$root/a/secrets/: .*contents were not checked" "$tmp/dry"'
fi
# non-permission failures are reported, not escalated to sudo
rm -f "$tmp/sudo.log"; rm -rf "$tmp/s2"
chk "bad FLEET_UID reports the real error and does not use sudo" '! FLEET_SECRETS_DIR="$tmp/s2" FLEET_UID=nosuchuser "$s" >/dev/null 2>"$tmp/err" && [ ! -e "$tmp/sudo.log" ] && grep -qi "invalid" "$tmp/err"'
chk "sudo was never needed in this test" '[ ! -e "$tmp/sudo.log" ]'

[ $fail = 0 ] && echo "check-setup-secrets: OK"; exit $fail
