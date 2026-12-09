#!/usr/bin/env bash
# Host-secrets preflight. Source it (defines fleet_preflight) or run it directly.
#   scripts/preflight.sh [instance ...]   (default: every directory under instances/)
# Secrets root: FLEET_SECRETS_DIR, default ${ORCA_FLEET_SECRETS:-/etc/orca-fleet}.
# Fails with a message naming the exact missing path or loose mode.

_fleet_mode() { stat -c '%a' "$1"; }

# fleet_preflight <secrets-root> <instance>...  -> 0 if all secrets exist with correct modes
fleet_preflight() {
  local root="$1"; shift
  local rc=0 name f
  for name in "$@"; do
    for f in ts.env tokens.env; do
      if [ ! -f "$root/$name/$f" ]; then
        echo "PREFLIGHT FAIL: missing secret file $root/$name/$f" >&2; rc=1
      elif [ "$(_fleet_mode "$root/$name/$f")" != 600 ]; then
        echo "PREFLIGHT FAIL: $root/$name/$f has mode $(_fleet_mode "$root/$name/$f"), expected 600" >&2; rc=1
      fi
    done
    if [ ! -d "$root/$name/ssh" ]; then
      echo "PREFLIGHT FAIL: missing secret directory $root/$name/ssh" >&2; rc=1
    else
      if [ "$(_fleet_mode "$root/$name/ssh")" != 700 ]; then
        echo "PREFLIGHT FAIL: $root/$name/ssh has mode $(_fleet_mode "$root/$name/ssh"), expected 700" >&2; rc=1
      fi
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
    names=(); for d in "$repo"/instances/*/; do [ -d "$d" ] && names+=("$(basename "$d")"); done
  fi
  fleet_preflight "$root" "${names[@]}"
fi
