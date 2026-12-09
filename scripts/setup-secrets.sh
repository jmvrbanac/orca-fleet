#!/usr/bin/env bash
# Scaffold the host secrets layout for every instance in your fleet/ (see docs/host-secrets.md).
#   scripts/setup-secrets.sh [--dry-run]
# Creates <root>/<name>/{ts.env,tokens.env,ssh/} with the right modes and owners. It never writes
# secret values and never overwrites or truncates a file that exists (it only fixes mode/owner).
# Safe to re-run. Uses sudo only for steps your user cannot do itself.
# Root: FLEET_SECRETS_DIR, else ORCA_FLEET_SECRETS, else /etc/orca-fleet. ssh/ owner: FLEET_UID (default 1000).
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

# priv <cmd...>: run directly, fall back to sudo if that fails (e.g. /etc, or chown to another uid).
priv() {
  if [ "$dry" = 1 ]; then echo "would run: $*"; return 0; fi
  "$@" 2>/dev/null || sudo "$@"
}
say() { if [ "$dry" = 1 ]; then echo "would $1"; else echo "$1"; fi; }

# ensure_dir <path> <mode> <uid> <gid>
ensure_dir() {
  if [ ! -d "$1" ]; then
    say "create: $1 (mode $2, uid $3)"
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
  if [ "$m" != "$2" ]; then say "fixed: $1 mode $m -> $2"; priv chmod "$2" "$1" || return 1; fi
  if [ "$o" != "$3" ]; then say "fixed: $1 owner uid $o -> $3"; priv chown "$3:$4" "$1" || return 1; fi
}
# ensure_file <path>: empty 600 file owned by you if missing; never touches content.
ensure_file() {
  if [ ! -e "$1" ]; then
    say "create: $1 (empty, mode 600)"
    priv install -m 600 -o "$me" -g "$mygid" /dev/null "$1" || return 1
  else
    fix_attrs "$1" 600 "$me" "$mygid"
  fi
}
# ensure_ssh <dir>: dir 700, files 600, everything owned by the container uid.
ensure_ssh() {
  local d="$1" bad
  ensure_dir "$d" 700 "$cuid" "$cuid" || return 1
  [ "$dry" = 1 ] && [ ! -d "$d" ] && return 0
  bad="$(find "$d" \( ! -uid "$cuid" -o \( -type d ! -perm 700 \) -o \( -type f ! -perm 600 \) \) -print -quit 2>/dev/null)" || bad="unreadable"
  [ -z "$bad" ] && return 0
  say "fixed: modes/owner under $d"
  priv chown -R "$cuid:$cuid" "$d" || return 1
  priv find "$d" -type d -exec chmod 700 {} + || return 1
  priv find "$d" -type f -exec chmod 600 {} + || return 1
}

rc=0
ensure_dir "$root" 700 "$me" "$mygid" || rc=1
for n in "${names[@]}"; do
  ensure_dir "$root/$n" 700 "$me" "$mygid" || rc=1
  ensure_file "$root/$n/ts.env" || rc=1
  ensure_file "$root/$n/tokens.env" || rc=1
  ensure_ssh "$root/$n/ssh" || rc=1
done
[ "$rc" = 0 ] || { echo "setup-secrets: some steps failed" >&2; exit 1; }

echo
echo "To do (fill these in yourself; this script never writes secret values):"
for n in "${names[@]}"; do
  tag="$(sed -n 's/.*--advertise-tags=\(tag:[A-Za-z0-9_-]*\).*/\1/p' "$FLEET/instances/$n/tailscale.env" 2>/dev/null | head -n1)"
  echo "  $n"
  if [ -s "$root/$n/ts.env" ]; then :; else echo "    - $root/$n/ts.env: add TS_AUTHKEY=tskey-... (reusable off, pre-approved, tag ${tag:-<instance tag>} only)"; fi
  if [ -s "$root/$n/tokens.env" ]; then :; else echo "    - $root/$n/tokens.env: add KEY=value tokens (GitHub, Linear, Slack, ...), or leave empty if none"; fi
  if [ -d "$root/$n/ssh" ] && [ -z "$(find "$root/$n/ssh" -type f -print -quit 2>/dev/null)" ]; then
    echo "    - $root/$n/ssh/: add this instance's keys (owned by uid $cuid, mode 600), or leave empty if none"
  fi
  case "$n" in *prod*) echo "    - prod: use narrow, deploy-only credentials; review docs/host-secrets.md#narrow-credentials-for-work-prod-1" ;; esac
done
echo
echo "Then run scripts/preflight.sh to verify, and scripts/up.sh -d to start."
