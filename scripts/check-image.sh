#!/usr/bin/env bash
# Usage: scripts/check-image.sh <image>
# Exits 0 when the golden image has no secrets/state baked in and its CLIs run.
set -u
img="${1:?usage: $0 <image>}"
fail=0
bad() { echo "FAIL: $*" >&2; fail=1; }

if ! docker image inspect "$img" >/dev/null 2>&1; then
  echo "FAIL: image '$img' does not exist" >&2
  exit 1
fi

# Run a command in the image, bypassing the entrypoint.
run() { docker run --rm --entrypoint "$1" "$img" "${@:2}"; }

# 1. /home/orca/.ssh must not exist (an empty dir is also rejected: nothing should pre-create it)
if run sh -c 'test -e /home/orca/.ssh && echo EXISTS' | grep -q EXISTS; then
  bad "/home/orca/.ssh exists in image"
fi

# 2. Key/cert files anywhere in the image.
# Scan excludes (explicit):
#   /proc /sys /dev           pseudo-filesystems
#   /etc/ssl/certs            system CA bundle (public *.pem, not secrets)
#   /usr/share/ca-certificates system CA bundle (public, not secrets)
found=$(run sh -c '
  find / \( -path /proc -o -path /sys -o -path /dev -o -path /etc/ssl/certs -o -path /usr/share/ca-certificates \) -prune -o \
    -type f \( -name "id_rsa*" -o -name "id_ed25519*" -o -name "*.pem" \) -print 2>/dev/null')
if [ -n "$found" ]; then
  bad "key-like files present:
$found"
fi

# 3. tskey- strings under /home/orca or /etc
if run sh -c 'grep -rIl "tskey-" /home/orca /etc 2>/dev/null' | grep -q .; then
  bad "tskey- string found under /home/orca or /etc"
fi

# 4. no tailscale binaries
for t in tailscale tailscaled; do
  if run sh -c "command -v $t" >/dev/null 2>&1; then
    bad "$t is on PATH"
  fi
done

# 5. CLIs run
run orca-ide --version >/dev/null 2>&1 || bad "orca-ide --version failed"
run claude --version >/dev/null 2>&1 || bad "claude --version failed"

if [ "$fail" -eq 0 ]; then
  echo "PASS: $img"
fi
exit "$fail"
