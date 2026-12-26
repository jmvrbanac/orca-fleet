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

# --- optional secrets/ directory (same rules as ssh/) ---
unset FLEET
export FLEET_UID="$(id -u)"
p="$tmp/p/a"; sd="$p/secrets"
mkdir -p "$p/ssh"; chmod 700 "$p/ssh"; touch "$p/ts.env" "$p/tokens.env"; chmod 600 "$p/ts.env" "$p/tokens.env"
pf() { fleet_preflight "$tmp/p" a >"$tmp/o3" 2>&1; }
chk "no secrets dir passes" 'pf'
mkdir "$sd"; chmod 700 "$sd"; echo v >"$sd/f"; chmod 600 "$sd/f"; mkdir "$sd/sub"; chmod 700 "$sd/sub"
chk "private secrets dir passes" 'pf'
chmod 755 "$sd"
chk "secrets dir 755 fails" '! pf && grep -q "FAIL: $sd has mode 755, expected 700" "$tmp/o3"'
chmod 700 "$sd"; chmod 644 "$sd/f"
chk "secrets file 644 fails" '! pf && grep -q "FAIL: $sd/f has mode 644, expected 600" "$tmp/o3"'
chmod 600 "$sd/f"; touch "$sd/sub/file"; chmod 644 "$sd/sub/file"
chk "nested secrets file 644 fails" '! pf && grep -q "FAIL: $sd/sub/file has mode 644" "$tmp/o3"'
chmod 600 "$sd/sub/file"
chk "wrong secrets owner fails" '! FLEET_UID=4242 pf && grep -q "FAIL: $sd is owned by uid $(id -u), expected container uid 4242" "$tmp/o3" && grep -q "FAIL: $sd/f is owned by" "$tmp/o3"'
mv "$sd" "$tmp/realsecrets"; ln -s "$tmp/realsecrets" "$sd"
chk "symlinked secrets fails" '! pf && grep -q "FAIL: $sd .*symlink" "$tmp/o3"'
rm "$sd"; ln -s "$tmp/nowhere" "$sd"
chk "dangling secrets symlink fails" '! pf && grep -q "FAIL: $sd .*symlink" "$tmp/o3"'
rm "$sd"; touch "$sd"; chmod 600 "$sd"
chk "regular file as secrets fails" '! pf && grep -q "FAIL: $sd .*directory" "$tmp/o3"'
[ $fail = 0 ] && echo "check-preflight: OK"; exit $fail
