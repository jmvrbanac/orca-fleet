#!/usr/bin/env bash
# Host-secrets preflight. Source it (defines fleet_preflight) or run it directly.
#   scripts/preflight.sh [instance ...]   (default: every directory under <fleet>/instances/)
# Secrets root: FLEET_SECRETS_DIR, default ${ORCA_FLEET_SECRETS:-/etc/orca-fleet}.
# Fails with a message naming the exact missing path or loose mode.

_fleet_mode() { stat -c '%a' "$1"; }
# Owner uid check is via this wrapper so tests can stub it. Container uid: FLEET_UID (default 1000).
_fleet_owner() { stat -c '%u' "$1"; }
_fleet_uid() { echo "${FLEET_UID:-1000}"; }

# fleet_preflight <secrets-root> <instance>...  -> 0 if all secrets exist with correct modes
fleet_preflight() {
  local root="$1"; shift
  local rc=0 name f
  for name in "$@"; do
    for f in ts.env tokens.env; do
      if [ ! -e "$root/$name/$f" ]; then
        echo "PREFLIGHT FAIL: missing secret file $root/$name/$f" >&2; rc=1
      elif [ ! -f "$root/$name/$f" ] || [ ! -r "$root/$name/$f" ]; then
        echo "PREFLIGHT FAIL: cannot read secret file $root/$name/$f (permission? it must be a regular file readable by the user running compose)" >&2; rc=1
      elif [ "$(_fleet_mode "$root/$name/$f")" != 600 ]; then
        echo "PREFLIGHT FAIL: $root/$name/$f has mode $(_fleet_mode "$root/$name/$f"), expected 600" >&2; rc=1
      fi
    done
    if [ ! -e "$root/$name/ssh" ]; then
      echo "PREFLIGHT FAIL: missing secret directory $root/$name/ssh" >&2; rc=1
    elif [ ! -d "$root/$name/ssh" ] || [ ! -r "$root/$name/ssh" ] || [ ! -x "$root/$name/ssh" ]; then
      echo "PREFLIGHT FAIL: cannot read secret directory $root/$name/ssh (permission?)" >&2; rc=1
    else
      if [ "$(_fleet_mode "$root/$name/ssh")" != 700 ]; then
        echo "PREFLIGHT FAIL: $root/$name/ssh has mode $(_fleet_mode "$root/$name/ssh"), expected 700" >&2; rc=1
      fi
      while IFS= read -r -d '' f; do
        [ "$(_fleet_owner "$f")" = "$(_fleet_uid)" ] || { echo "PREFLIGHT FAIL: $f is owned by uid $(_fleet_owner "$f"), expected container uid $(_fleet_uid) (run: chown -R $(_fleet_uid):$(_fleet_uid) $root/$name/ssh)" >&2; rc=1; }
      done < <(find "$root/$name/ssh" \( -type d -o -type f \) -print0)
      while IFS= read -r f; do
        [ "$(_fleet_mode "$f")" = 600 ] || { echo "PREFLIGHT FAIL: $f has mode $(_fleet_mode "$f"), expected 600" >&2; rc=1; }
      done < <(find "$root/$name/ssh" -type f)
    fi
  done
  return $rc
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -u
  repo="$(cd "$(dirname "$0")/.." && pwd)"
  root="${FLEET_SECRETS_DIR:-${ORCA_FLEET_SECRETS:-/etc/orca-fleet}}"
  if [ $# -gt 0 ]; then names=("$@"); else
    . "$repo/scripts/fleet-dir.sh"; resolve_fleet_dir || exit 1
    names=(); for d in "$FLEET"/instances/*/; do [ -d "$d" ] && names+=("$(basename "$d")"); done
  fi
  if [ "${#names[@]}" -eq 0 ]; then echo "PREFLIGHT FAIL: no instances found under $FLEET/instances" >&2; exit 1; fi
  fleet_preflight "$root" "${names[@]}"
fi
