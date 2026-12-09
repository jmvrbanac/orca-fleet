#!/usr/bin/env bash
# Create your own fleet/ directory from examples/ (your config; git-ignored, never overwritten).
#   scripts/init-fleet.sh
# Afterwards: edit fleet/policy.hujson (your Tailscale login) and fleet/instances/*, delete or
# rename instances you do not want. Tip: `git init` inside fleet/ to version your config privately.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
dest="$repo/fleet"
[ -e "$dest" ] && { echo "init-fleet: $dest already exists; not touching it" >&2; exit 1; }
mkdir -p "$dest" && cp -r "$repo/examples/instances" "$dest/instances" && cp "$repo/examples/policy.hujson" "$dest/policy.hujson" || exit 1
git -C "$repo" rev-parse HEAD >"$dest/.init-from" 2>/dev/null || true
echo "init-fleet: created $dest"
echo "next: edit fleet/policy.hujson (replace you@example.com), fleet/instances/*, then docs/host-secrets.md"
