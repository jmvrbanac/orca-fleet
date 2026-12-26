#!/usr/bin/env bash
# Scaffold the host secrets layout for every instance in your fleet/ (see docs/host-secrets.md).
#   scripts/setup-secrets.sh [--dry-run]
# Creates <root>/<name>/{ts.env,tokens.env,ssh/,secrets/} with the right modes and owners. It never writes
# secret values and never overwrites or truncates a file that exists (it only fixes mode/owner).
# Safe to re-run. Uses sudo only for steps your user cannot do itself.
# Root: FLEET_SECRETS_DIR, else ORCA_FLEET_SECRETS, else /etc/orca-fleet. ssh/ and secrets/ owner: FLEET_UID (default 1000).
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
dry=0
case "${1:-}" in
  --dry-run) dry=1 ;;
  "") ;;
  *) echo "usage: scripts/setup-secrets.sh [--dry-run]" >&2; exit 2 ;;
esac
. "$repo/scripts/fleet-dir.sh"; require_real_fleet || exit 1

root="${FLEET_SECRETS_DIR:-${ORCA_FLEET_SECRETS:-/etc/orca-fleet}}"
cuid="${FLEET_UID:-1000}"
me="$(id -u)"; mygid="$(id -g)"

names=()
for d in "$FLEET"/instances/*/; do
  [ -d "$d" ] || continue
  n="$(basename "$d")"
  [[ "$n" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "setup-secrets: bad instance name '$n' (use lowercase letters, digits, hyphens)" >&2; exit 1; }
  names+=("$n")
done
[ "${#names[@]}" -gt 0 ] || { echo "setup-secrets: no instances under $FLEET/instances" >&2; exit 1; }

# priv <cmd...>: run directly; only on a permission error retry with sudo (sudo -n without a tty).
# Any other failure is reported as is, never escalated.
priv() {
  if [ "$dry" = 1 ]; then echo "would run: $*"; return 0; fi
  local err
  err="$("$@" 2>&1 >/dev/null)" && return 0
  case "$err" in
    *"Permission denied"*|*"Operation not permitted"*)
      if [ -t 0 ]; then sudo "$@"; else sudo -n "$@"; fi ;;
    *) echo "setup-secrets: '$*' failed: $err" >&2; return 1 ;;
  esac
}
# say <real-verb> <dry-run-verb> <text>
say() { if [ "$dry" = 1 ]; then echo "would $2: $3"; else echo "$1: $3"; fi; }
# nolink <path>: refuse symlinks and non-regular things (chmod/chown would follow them, maybe as root).
nolink() {
  if [ -L "$1" ]; then echo "setup-secrets: $1 is a symlink; refusing to follow it (replace it with a real file or directory)" >&2; return 1; fi
}

# ensure_dir <path> <mode> <uid> <gid>
ensure_dir() {
  if [ ! -d "$1" ]; then
    say create create "$1 (mode $2, uid $3)"
    priv install -d -m "$2" -o "$3" -g "$4" "$1" || return 1
  else
    fix_attrs "$1" "$2" "$3" "$4"
  fi
}
# fix_attrs <path> <mode> <uid> <gid>
fix_attrs() {
  local m o
  m="$(stat -c '%a' "$1" 2>/dev/null)" || return 0
  o="$(stat -c '%u' "$1" 2>/dev/null)" || return 0
  if [ "$m" != "$2" ]; then say fixed fix "$1 mode $m -> $2"; priv chmod "$2" "$1" || return 1; fi
  if [ "$o" != "$3" ]; then say fixed fix "$1 owner uid $o -> $3"; priv chown "$3:$4" "$1" || return 1; fi
}
# ensure_file <path>: empty 600 file owned by you if missing; never touches content.
ensure_file() {
  nolink "$1" || return 1
  if [ -e "$1" ] && [ ! -f "$1" ]; then echo "setup-secrets: $1 exists but is not a regular file" >&2; return 1; fi
  if [ ! -e "$1" ]; then
    say create create "$1 (empty, mode 600)"
    priv install -m 600 -o "$me" -g "$mygid" /dev/null "$1" || return 1
  else
    fix_attrs "$1" 600 "$me" "$mygid"
  fi
}
# ensure_private_dir <dir>: dir 700, files 600, everything owned by the container uid.
# If you cannot read the dir (owned by another uid), only its own mode/owner are checked.
ensure_private_dir() {
  local d="$1" bad
  nolink "$d" || return 1
  ensure_dir "$d" 700 "$cuid" "$cuid" || return 1
  [ -d "$d" ] || return 0
  [ -r "$d" ] && [ -x "$d" ] || return 0
  bad="$(find "$d" \( ! -uid "$cuid" -o \( -type d ! -perm 700 \) -o \( -type f ! -perm 600 \) \) -print -quit 2>/dev/null)" || bad="unreadable"
  [ -z "$bad" ] && return 0
  say fixed fix "modes/owner under $d"
  priv chown -R "$cuid:$cuid" "$d" || return 1
  priv find "$d" -type d -exec chmod 700 {} + || return 1
  priv find "$d" -type f -exec chmod 600 {} + || return 1
}

if [ "$me" = 0 ] && [ -n "${SUDO_UID:-}" ]; then
  echo "setup-secrets: warning: running under sudo, so files will be owned by root (and FLEET_SECRETS_DIR is not passed through). Run it as your normal user; it asks for sudo itself when needed." >&2
fi

# The root must look like a dedicated secrets dir: we may chmod/chown it, so never do that to /etc, $HOME, etc.
if [[ ! "$root" =~ ^/[^/]+/[^/]+ ]] || [ "$root" = "${HOME:-}" ]; then
  echo "setup-secrets: refusing secrets root '$root' (use a dedicated directory such as /etc/orca-fleet)" >&2; exit 1
fi
if [ -e "$root" ]; then
  [ -d "$root" ] || { echo "setup-secrets: secrets root $root exists but is not a directory" >&2; exit 1; }
  entries="$(ls -A "$root")" || { echo "setup-secrets: cannot read secrets root $root (permission?)" >&2; exit 1; }
  while IFS= read -r e; do
    [ -z "$e" ] && continue
    if [ ! -d "$root/$e" ] || [[ ! "$e" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
      echo "setup-secrets: $root does not look like a secrets directory (unexpected entry '$e'); refusing to change it" >&2; exit 1
    fi
  done <<<"$entries"
fi

rc=0
ensure_dir "$root" 700 "$me" "$mygid" || rc=1
for n in "${names[@]}"; do
  nolink "$root/$n" || { rc=1; continue; }
  ensure_dir "$root/$n" 700 "$me" "$mygid" || rc=1
  ensure_file "$root/$n/ts.env" || rc=1
  ensure_file "$root/$n/tokens.env" || rc=1
  ensure_private_dir "$root/$n/ssh" || rc=1
  ensure_private_dir "$root/$n/secrets" || rc=1
done
[ "$rc" = 0 ] || { echo "setup-secrets: some steps failed" >&2; exit 1; }

echo
echo "To do (fill these in yourself; this script never writes secret values):"
for n in "${names[@]}"; do
  tag="$(sed -n 's/.*--advertise-tags=\(tag:[A-Za-z0-9_-]*\).*/\1/p' "$FLEET/instances/$n/tailscale.env" 2>/dev/null | head -n1)"
  echo "  $n"
  if [ -s "$root/$n/ts.env" ]; then :; else echo "    - $root/$n/ts.env: add TS_AUTHKEY=tskey-... (reusable off, pre-approved, tag ${tag:-<instance tag>} only)"; fi
  if [ -s "$root/$n/tokens.env" ]; then :; else echo "    - $root/$n/tokens.env: add KEY=value tokens (GitHub, Linear, Slack, ...), or leave empty if none"; fi
  if [ -d "$root/$n/ssh" ] && { [ ! -r "$root/$n/ssh" ] || [ ! -x "$root/$n/ssh" ]; }; then
    echo "    - $root/$n/ssh/: owned by uid $cuid and not readable by you, so its contents were not checked (preflight needs that uid or root)"
  elif [ -d "$root/$n/ssh" ] && [ -z "$(find "$root/$n/ssh" -type f -print -quit 2>/dev/null)" ]; then
    echo "    - $root/$n/ssh/: add this instance's keys (owned by uid $cuid, mode 600), or leave empty if none"
  fi
  if [ -d "$root/$n/secrets" ] && { [ ! -r "$root/$n/secrets" ] || [ ! -x "$root/$n/secrets" ]; }; then
    echo "    - $root/$n/secrets/: owned by uid $cuid and not readable by you, so its contents were not checked (preflight needs that uid or root)"
  fi
  case "$n" in *prod*) echo "    - prod: use narrow, deploy-only credentials; review docs/host-secrets.md#narrow-credentials-for-work-prod-1" ;; esac
done
echo
echo "Then run scripts/preflight.sh to verify, and scripts/up.sh -d to start."
