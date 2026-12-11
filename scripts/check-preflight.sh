#!/usr/bin/env bash
# Offline test: preflight tells "missing" apart from "cannot enter the instance directory".
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)" || exit 1; trap 'chmod -R u+rwx "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT
. "$repo/scripts/preflight.sh"
fail=0; chk() { if ! eval "$2"; then echo "FAIL: $1" >&2; fail=1; fi; }
if [ "$(id -u)" = 0 ]; then echo "check-preflight: SKIPPED (root can enter any directory)"; exit 0; fi
mkdir -p "$tmp/root/a" "$tmp/root/b/ssh"
fleet_preflight "$tmp/root" a >"$tmp/o1" 2>&1
chk "plain missing file says missing" 'grep -q "missing secret file $tmp/root/a/ts.env" "$tmp/o1"'
mkdir "$tmp/root/c"; touch "$tmp/root/c/ts.env"; chmod 000 "$tmp/root/c"
fleet_preflight "$tmp/root" c >"$tmp/o2" 2>&1
chk "unenterable instance dir is not reported as missing" '! grep -q "missing secret" "$tmp/o2" && grep -q "no permission to enter $tmp/root/c" "$tmp/o2"'
chk "unenterable dir report names the fix" 'grep -q "chown" "$tmp/o2"'
chk "unenterable dir still fails" '! fleet_preflight "$tmp/root" c >/dev/null 2>&1'
[ $fail = 0 ] && echo "check-preflight: OK"; exit $fail
