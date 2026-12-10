#!/usr/bin/env bash
# Install and load the AppArmor profile the Docker sidecar needs (see docs/docker.md).
#   scripts/setup-apparmor.sh [--dry-run] [--force]
# Copies host/apparmor/orca-fleet-dind to /etc/apparmor.d/orca-fleet-dind (mode 644, root) and loads it
# with apparmor_parser -r. Safe to re-run. Uses sudo only for steps your user cannot do itself
# (sudo -n without a tty). Does nothing unless some instance in your fleet has docker.env; --force skips that check and needs no fleet/ directory.
# APPARMOR_DIR overrides /etc/apparmor.d (for tests).
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
dry=0; force=0
for a in "$@"; do
  case "$a" in
    --dry-run) dry=1 ;;
    --force) force=1 ;;
    *) echo "usage: scripts/setup-apparmor.sh [--dry-run] [--force]" >&2; exit 2 ;;
  esac
done
. "$repo/scripts/fleet-dir.sh"
# --force installs without looking at any fleet, so it must not require fleet/ to exist.
if [ "$force" = 0 ]; then require_real_fleet || exit 1; fi

src="$repo/host/apparmor/orca-fleet-dind"
dir="${APPARMOR_DIR:-/etc/apparmor.d}"
dest="$dir/orca-fleet-dind"
[ -f "$src" ] || { echo "setup-apparmor: missing $src" >&2; exit 1; }

if [ "$force" = 0 ]; then
  have=0
  for d in "$FLEET"/instances/*/; do [ -f "${d}docker.env" ] && have=1; done
  if [ "$have" = 0 ]; then
    echo "setup-apparmor: no instance in $FLEET has docker.env, so the profile is not needed (use --force to install anyway)" >&2
    exit 1
  fi
fi
if ! command -v apparmor_parser >/dev/null 2>&1; then
  echo "setup-apparmor: apparmor_parser not found; install the apparmor package (or this host does not use AppArmor and needs no profile)" >&2
  exit 1
fi

priv() {
  if [ "$dry" = 1 ]; then echo "would run: $*"; return 0; fi
  local err
  err="$("$@" 2>&1 >/dev/null)" && return 0
  case "$err" in
    *"Permission denied"*|*"Operation not permitted"*|*"must be root"*|*"are you root"*|*"You need root"*|*"not permitted"*)
      if [ -t 0 ]; then sudo "$@"; else sudo -n "$@"; fi ;;
    *) echo "setup-apparmor: '$*' failed: $err" >&2; return 1 ;;
  esac
}

if [ -L "$dest" ]; then echo "setup-apparmor: $dest is a symlink; refusing to follow it" >&2; exit 1; fi
if [ "$dry" = 1 ]; then echo "would install: $src -> $dest (mode 644, owner root)"; else echo "install: $src -> $dest (mode 644, owner root)"; fi
priv install -m 644 -o root -g root "$src" "$dest" || { echo "setup-apparmor: install failed" >&2; exit 1; }
if [ "$dry" = 1 ]; then echo "would load: orca-fleet-dind"; else echo "load: orca-fleet-dind"; fi
priv apparmor_parser -r "$dest" || { echo "setup-apparmor: apparmor_parser -r failed" >&2; exit 1; }
echo "Done. Run scripts/preflight.sh to verify (it may only warn if /sys/kernel/security/apparmor/profiles is root-only)."
