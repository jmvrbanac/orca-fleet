#!/usr/bin/env bash
# Offline test of scripts/setup-apparmor.sh (--dry-run only, fake sudo and apparmor_parser) and of the
# AppArmor check in scripts/preflight.sh (fixture files via APPARMOR_ENABLED_FILE / APPARMOR_PROFILES_FILE).
# Never touches /etc/apparmor.d and never loads a profile.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)" || exit 1; trap 'rm -rf "$tmp"' EXIT
s="$repo/scripts/setup-apparmor.sh"
mkdir "$tmp/bin"
printf '#!/bin/sh\necho "$@" >>"%s/sudo.log"\nexit 1\n' "$tmp" >"$tmp/bin/sudo"
printf '#!/bin/sh\necho "$@" >>"%s/parser.log"\nexit 0\n' "$tmp" >"$tmp/bin/apparmor_parser"
# fake docker for the root-only-profiles probe: behaviour chosen by $STUB_DOCKER
cat >"$tmp/bin/docker" <<'EOS'
#!/bin/sh
echo "$@" >>"$STUB_LOG"
case "$STUB_DOCKER" in
  ok) exit 0 ;;
  missing) echo "docker: Error response from daemon: AppArmor profile \"orca-fleet-dind\" not found" >&2; exit 126 ;;
  *) echo "docker: Cannot connect to the Docker daemon" >&2; exit 1 ;;
esac
EOS
chmod +x "$tmp/bin/docker"
chmod +x "$tmp/bin/sudo" "$tmp/bin/apparmor_parser"
export PATH="$tmp/bin:$PATH"
fail=0; chk() { if ! eval "$2"; then echo "FAIL: $1" >&2; fail=1; fi; }

fleet="$tmp/fleet"; mkdir -p "$fleet/instances/a" "$fleet/instances/b"
export FLEET_DIR="$fleet"
dest=/etc/apparmor.d/orca-fleet-dind
before="$(stat -c '%Y' "$dest" 2>/dev/null || echo absent)"

chk "profile file exists and grants userns" 'grep -q "profile orca-fleet-dind" "$repo/host/apparmor/orca-fleet-dind" && grep -q "userns," "$repo/host/apparmor/orca-fleet-dind"'
chk "dry-run without a docker instance refuses" '! "$s" --dry-run >"$tmp/o0" 2>&1 && grep -q -- "--force" "$tmp/o0"'
touch "$fleet/instances/a/docker.env"
chk "dry-run prints install and load steps" '"$s" --dry-run >"$tmp/o1" 2>&1 && grep -q "would run: .*install.*orca-fleet-dind" "$tmp/o1" && grep -q "apparmor_parser -r" "$tmp/o1"'
chk "dry-run changes nothing (no sudo, no parser, dest unchanged)" '[ ! -e "$tmp/sudo.log" ] && [ ! -e "$tmp/parser.log" ] && [ "$(stat -c %Y "$dest" 2>/dev/null || echo absent)" = "$before" ]'
rm "$fleet/instances/a/docker.env"
chk "--force --dry-run works without a docker instance" '"$s" --force --dry-run >/dev/null 2>&1'
chk "unknown option fails" '! "$s" --bogus >/dev/null 2>&1'
chk "missing apparmor_parser gives a clear message" '! PATH="/usr/bin:/bin" /bin/bash "$s" --force --dry-run >"$tmp/o2" 2>&1 && grep -q "apparmor_parser" "$tmp/o2"'

# --- preflight fixtures ---
. "$repo/scripts/preflight.sh"
sec="$tmp/secrets"
for n in a b; do
  mkdir -p "$sec/$n/ssh"; chmod 700 "$sec/$n/ssh"
  echo x >"$sec/$n/ts.env"; echo x >"$sec/$n/tokens.env"; chmod 600 "$sec/$n/ts.env" "$sec/$n/tokens.env"
done
export FLEET_UID="$(id -u)" FLEET="$fleet"
echo Y >"$tmp/enabled"; printf 'docker-default (enforce)\n' >"$tmp/profiles"
export APPARMOR_ENABLED_FILE="$tmp/enabled" APPARMOR_PROFILES_FILE="$tmp/profiles"
pf() { fleet_preflight "$sec" a b >"$tmp/pf" 2>&1; }

chk "no docker.env, profile absent: passes" 'pf'
touch "$fleet/instances/b/docker.env"
chk "docker.env, enabled, profile absent: fails naming the installer" '! pf && grep -q "scripts/setup-apparmor.sh" "$tmp/pf"'
printf 'docker-default (enforce)\norca-fleet-dind (unconfined)\n' >"$tmp/profiles"
chk "profile present: passes" 'pf'
printf 'docker-default (enforce)\n' >"$tmp/profiles"; echo N >"$tmp/enabled"
chk "AppArmor disabled: passes" 'pf'
echo Y >"$tmp/enabled"; chmod 000 "$tmp/profiles"
if [ ! -r "$tmp/profiles" ]; then
  export STUB_LOG="$tmp/docker.log"
  STUB_DOCKER=ok; export STUB_DOCKER
  chk "unreadable profiles, docker probe succeeds: passes" 'pf && grep -q "apparmor=orca-fleet-dind" "$STUB_LOG" && grep -q -- "--pull=never" "$STUB_LOG" && grep -q -- "--network none" "$STUB_LOG"'
  STUB_DOCKER=missing
  chk "unreadable profiles, probe says profile missing: fails naming the installer" '! pf && grep -q "scripts/setup-apparmor.sh" "$tmp/pf"'
  STUB_DOCKER=other
  chk "unreadable profiles, probe inconclusive: warns and passes" 'pf && grep -qi "warn" "$tmp/pf" && grep -q "setup-apparmor" "$tmp/pf"'
  STUB_DOCKER=ok; ORCA_IMAGE=orca-test/img:1; export ORCA_IMAGE
  chk "probe uses ORCA_IMAGE" 'pf && grep -q "orca-test/img:1" "$STUB_LOG"'
  unset ORCA_IMAGE
  chk "docker missing: warns and passes" 'DOCKER_BIN=/nonexistent/docker pf && grep -qi "warn" "$tmp/pf"'
fi
chmod 600 "$tmp/profiles"
# Real securityfs case: the file's mode says world-readable (-r true) but open() is refused for non-root.
# A directory reproduces it: `[ -r ]` passes, reading fails. Must take the docker-probe path, never grep.
mkdir "$tmp/profiles.d"; export APPARMOR_PROFILES_FILE="$tmp/profiles.d"
export STUB_LOG="$tmp/docker.log"; : >"$STUB_LOG"
STUB_DOCKER=ok; export STUB_DOCKER
chk "mode-readable but unopenable profiles file, probe succeeds: passes, no grep error" 'pf && grep -q "apparmor=orca-fleet-dind" "$STUB_LOG" && ! grep -qi "permission denied\|grep:\|PREFLIGHT FAIL" "$tmp/pf"'
STUB_DOCKER=missing
chk "mode-readable but unopenable profiles file, probe says missing: fails naming the installer" '! pf && grep -q "scripts/setup-apparmor.sh" "$tmp/pf"'
STUB_DOCKER=other
chk "mode-readable but unopenable profiles file, probe inconclusive: warns and passes" 'pf && grep -qi "warn" "$tmp/pf"'
export APPARMOR_PROFILES_FILE="$tmp/profiles"
export APPARMOR_ENABLED_FILE="$tmp/nonexistent"
chk "no AppArmor on the host (enabled file missing): passes" 'pf'

[ $fail = 0 ] && echo "check-setup-apparmor: OK"; exit $fail
