#!/usr/bin/env bash
# Host-secrets preflight. Source it (defines fleet_preflight) or run it directly.
#   scripts/preflight.sh [instance ...]   (default: every directory under <fleet>/instances/)
# Secrets root: FLEET_SECRETS_DIR, default ${ORCA_FLEET_SECRETS:-/etc/orca-fleet}.
# Docker sidecar: if any instance has docker.env (looked up under $FLEET/instances/<name>/, so set FLEET
# or source fleet-dir.sh first; skipped when FLEET is unset) and AppArmor is enabled, the profile
# orca-fleet-dind must be loaded. Fixture overrides: APPARMOR_ENABLED_FILE, APPARMOR_PROFILES_FILE.
# The real profiles file is root-only: if it cannot be read, probe via the docker daemon instead
# (docker run --security-opt apparmor=orca-fleet-dind on $ORCA_IMAGE; DOCKER_BIN overrides docker):
# success passes, an apparmor/profile error fails, anything inconclusive WARNs and passes.
# <name>/secrets/ is optional; when present it must be a real directory with the same modes and owner as ssh/.
# Fails with a message naming the exact missing path or loose mode.

_fleet_mode() { stat -c '%a' "$1"; }
# Owner uid check is via this wrapper so tests can stub it. Container uid: FLEET_UID (default 1000).
_fleet_owner() { stat -c '%u' "$1"; }
_fleet_uid() { echo "${FLEET_UID:-1000}"; }

# _fleet_blocked <path>: prints the first parent directory of <path> that exists but this user cannot enter, if any.
# Without it a 700 directory owned by another user makes every file under it look "missing".
_fleet_blocked() {
  local p; p="$(dirname "$1")"
  while [ "$p" != / ] && [ "$p" != . ]; do
    if [ -d "$p" ] && [ ! -x "$p" ]; then echo "$p"; return 0; fi
    p="$(dirname "$p")"
  done
  return 1
}
# _fleet_gone <path> <what>: reports a path that does not exist, or one hidden behind a directory we cannot enter.
_fleet_gone() {
  local b
  if b="$(_fleet_blocked "$1")"; then
    echo "PREFLIGHT FAIL: cannot look at $2 $1: no permission to enter $b (owner $(stat -c '%U' "$b"), mode $(_fleet_mode "$b")). Run preflight as the user that owns it, or: sudo chown -R \$(id -un) $b" >&2
  else
    echo "PREFLIGHT FAIL: missing secret $2 $1" >&2
  fi
}

# _fleet_private_dir <dir>: dir mode 700, files 600, everything owned by the container uid -> 1 if not
_fleet_private_dir() {
  local d="$1" rc=0 f
  if [ ! -d "$d" ] || [ ! -r "$d" ] || [ ! -x "$d" ]; then
    echo "PREFLIGHT FAIL: cannot read secret directory $d (permission?)" >&2; return 1
  fi
  if [ "$(_fleet_mode "$d")" != 700 ]; then
    echo "PREFLIGHT FAIL: $d has mode $(_fleet_mode "$d"), expected 700" >&2; rc=1
  fi
  while IFS= read -r -d '' f; do
    [ "$(_fleet_owner "$f")" = "$(_fleet_uid)" ] || { echo "PREFLIGHT FAIL: $f is owned by uid $(_fleet_owner "$f"), expected container uid $(_fleet_uid) (run: chown -R $(_fleet_uid):$(_fleet_uid) $d)" >&2; rc=1; }
  done < <(find "$d" \( -type d -o -type f \) -print0)
  while IFS= read -r f; do
    [ "$(_fleet_mode "$f")" = 600 ] || { echo "PREFLIGHT FAIL: $f has mode $(_fleet_mode "$f"), expected 600" >&2; rc=1; }
  done < <(find "$d" -type f)
  return $rc
}

# fleet_preflight <secrets-root> <instance>...  -> 0 if all secrets exist with correct modes
fleet_preflight() {
  local root="$1"; shift
  local rc=0 name f
  for name in "$@"; do
    for f in ts.env tokens.env; do
      if [ ! -e "$root/$name/$f" ]; then
        _fleet_gone "$root/$name/$f" file; rc=1
      elif [ ! -f "$root/$name/$f" ] || [ ! -r "$root/$name/$f" ]; then
        echo "PREFLIGHT FAIL: cannot read secret file $root/$name/$f (permission? it must be a regular file readable by the user running compose)" >&2; rc=1
      elif [ "$(_fleet_mode "$root/$name/$f")" != 600 ]; then
        echo "PREFLIGHT FAIL: $root/$name/$f has mode $(_fleet_mode "$root/$name/$f"), expected 600" >&2; rc=1
      fi
    done
    if [ ! -e "$root/$name/ssh" ]; then
      _fleet_gone "$root/$name/ssh" directory; rc=1
    else
      _fleet_private_dir "$root/$name/ssh" || rc=1
    fi
    f="$root/$name/secrets"   # optional
    if [ -L "$f" ] || { [ -e "$f" ] && [ ! -d "$f" ]; }; then
      echo "PREFLIGHT FAIL: $f must be a real directory, not a symlink or other file" >&2; rc=1
    elif [ -e "$f" ]; then
      _fleet_private_dir "$f" || rc=1
    fi
  done
  _fleet_apparmor_check "$@" || rc=1
  return $rc
}

# _fleet_apparmor_check <instance>...  -> 1 if an instance has docker.env, AppArmor is on and the profile is not loaded
_fleet_apparmor_check() {
  local name want=0
  [ -n "${FLEET:-}" ] || return 0
  for name in "$@"; do [ -f "$FLEET/instances/$name/docker.env" ] && want=1; done
  [ "$want" = 1 ] || return 0
  local en="${APPARMOR_ENABLED_FILE:-/sys/module/apparmor/parameters/enabled}"
  local pr="${APPARMOR_PROFILES_FILE:-/sys/kernel/security/apparmor/profiles}"
  [ "$(cat "$en" 2>/dev/null)" = Y ] || return 0
  # `[ -r ]` is not enough: securityfs reports mode r--r--r-- but refuses open() to non-root, so try to read it.
  local profiles
  if ! profiles="$(cat "$pr" 2>/dev/null)"; then
    # Root-only profiles file: ask the docker daemon (runs as root) to start a throwaway container under the profile.
    local img="${ORCA_IMAGE:-orca-fleet/golden:latest}" dk="${DOCKER_BIN:-docker}" err
    if ! command -v "$dk" >/dev/null 2>&1; then
      echo "PREFLIGHT WARN: cannot read $pr (root-only) and docker is not available, so could not verify the AppArmor profile orca-fleet-dind; run scripts/setup-apparmor.sh if the docker sidecar fails" >&2
      return 0
    fi
    if err="$("$dk" run --rm --pull=never --network none --security-opt apparmor=orca-fleet-dind --entrypoint true "$img" 2>&1)"; then
      return 0
    fi
    case "$err" in
      *[Aa]pp[Aa]rmor*)
        echo "PREFLIGHT FAIL: AppArmor profile orca-fleet-dind is not loaded but an instance has docker.env; run scripts/setup-apparmor.sh" >&2
        return 1 ;;
    esac
    echo "PREFLIGHT WARN: cannot read $pr (root-only) and the docker probe with image $img was inconclusive ($(printf '%s' "$err" | head -n1)), so could not verify the AppArmor profile orca-fleet-dind; run scripts/setup-apparmor.sh if the docker sidecar fails" >&2
    return 0
  fi
  if ! printf '%s\n' "$profiles" | grep -q '^orca-fleet-dind '; then
    echo "PREFLIGHT FAIL: AppArmor profile orca-fleet-dind is not loaded but an instance has docker.env; run scripts/setup-apparmor.sh" >&2
    return 1
  fi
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
