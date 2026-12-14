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

# Canary: every scan below relies on `docker run` working. If it does not, FAIL
# instead of letting empty output read as "nothing found".
if [ "$(run sh -c 'echo ok' 2>/dev/null)" != "ok" ]; then
  echo "FAIL: canary 'docker run ... sh -c echo ok' did not print ok (docker or sh broken)" >&2
  exit 1
fi

# Each scan prints a trailing sentinel line; a missing sentinel means the run failed.
# scan <sh-script>: sets $scan_out (without sentinel); returns 1 if the run failed.
scan() {
  local raw
  raw=$(run sh -c "$1; echo SCAN_DONE" 2>/dev/null) || true
  case "$raw" in
    *SCAN_DONE) scan_out="${raw%SCAN_DONE}"; scan_out="${scan_out%$'\n'}"; return 0 ;;
    *) scan_out=""; return 1 ;;
  esac
}

# 1. /home/orca/.ssh may exist only as an EMPTY directory (mountpoint); any content fails.
if scan 'if [ -e /home/orca/.ssh ]; then if [ -d /home/orca/.ssh ] && [ -z "$(find /home/orca/.ssh -mindepth 1 2>/dev/null)" ]; then :; else echo BAD; fi; fi'; then
  [ -n "$scan_out" ] && bad "/home/orca/.ssh is not an empty directory in image"
else
  bad "scan 1 (.ssh) did not complete"
fi

# 1b. Mountpoint dirs exist and are owned by orca:orca.
if scan 'for d in /home/orca/.claude /home/orca/.ssh /home/orca/worktrees; do [ "$(stat -c %U:%G "$d" 2>/dev/null)" = orca:orca ] || echo "$d"; done'; then
  [ -n "$scan_out" ] && bad "missing or not orca-owned: $scan_out"
else
  bad "scan 1b (mountpoints) did not complete"
fi

# 2. Key/cert files anywhere in the image.
# Scan excludes (explicit):
#   /proc /sys /dev           pseudo-filesystems
#   /etc/ssl/certs            system CA bundle (public *.pem, not secrets)
#   /usr/share/ca-certificates system CA bundle (public, not secrets)
#   /opt/pyenv/versions/*/lib/python3.*/site-packages/pip/_vendor/certifi/cacert.pem
#                             pip's vendored CA bundle in the dev image (public, not secrets); that one
#                             file only, so any other key-like file beside it is still reported
if scan 'find / \( -path /proc -o -path /sys -o -path /dev -o -path /etc/ssl/certs -o -path /usr/share/ca-certificates -o -path "/opt/pyenv/versions/*/lib/python3.*/site-packages/pip/_vendor/certifi/cacert.pem" \) -prune -o -type f \( -name "id_rsa*" -o -name "id_ed25519*" -o -name "*.pem" \) -print 2>/dev/null'; then
  [ -n "$scan_out" ] && bad "key-like files present:
$scan_out"
else
  bad "scan 2 (key files) did not complete"
fi

# 3. tskey- strings under /home/orca or /etc
if scan 'grep -rIl "tskey-" /home/orca /etc 2>/dev/null'; then
  [ -n "$scan_out" ] && bad "tskey- string found: $scan_out"
else
  bad "scan 3 (tskey) did not complete"
fi

# 4. no tailscale binaries
for t in tailscale tailscaled; do
  if scan "command -v $t >/dev/null 2>&1 && echo FOUND"; then
    [ -n "$scan_out" ] && bad "$t is on PATH"
  else
    bad "scan 4 ($t) did not complete"
  fi
done

# 5. CLIs run
run orca-ide --version >/dev/null 2>&1 || bad "orca-ide --version failed"
run claude --version >/dev/null 2>&1 || bad "claude --version failed"

# 6. Docker CLI + compose plugin present (inert: no daemon, DOCKER_HOST unset)
run docker --version >/dev/null 2>&1 || bad "docker --version failed"
run docker compose version >/dev/null 2>&1 || bad "docker compose version failed"
if scan 'printenv DOCKER_HOST'; then
  [ -n "$scan_out" ] && bad "DOCKER_HOST is set in image: $scan_out"
else
  bad "scan 6 (DOCKER_HOST) did not complete"
fi

# 7. Optional per-instance shell file (spec: instance-shell-customization).
if scan 'grep -q "^if \[ -r /etc/orca/bashrc_extra \]; then \. /etc/orca/bashrc_extra; fi\$" /etc/bash.bashrc && echo OK'; then
  [ "$scan_out" = "OK" ] || bad "bash.bashrc does not source /etc/orca/bashrc_extra"
else
  bad "scan 7 (bashrc hook) did not complete"
fi
if scan '[ ! -e /etc/orca/bashrc_extra ] || echo BAD'; then
  [ -n "$scan_out" ] && bad "image ships /etc/orca/bashrc_extra"
else
  bad "scan 7 (no shipped bashrc_extra) did not complete"
fi
probe_dir=$(mktemp -d)
trap 'rm -rf "$probe_dir"' EXIT
chmod 755 "$probe_dir"
# bx <file> <bash args...>: stdout of bash in the image with <file> mounted as bashrc_extra
# (omit file with "-" to mount nothing). Stderr dropped (job-control noise without a tty).
bx() {
  local f="$1"; shift
  if [ "$f" = "-" ]; then
    docker run --rm --entrypoint bash "$img" "$@" 2>/dev/null
  else
    docker run --rm -v "$f:/etc/orca/bashrc_extra:ro" --entrypoint bash "$img" "$@" 2>/dev/null
  fi
}
printf 'alias zz_probe=true\n' > "$probe_dir/alias"
printf 'alias zz_broken=true\nfalse\nif then\n' > "$probe_dir/broken"
chmod 644 "$probe_dir/alias" "$probe_dir/broken"
case "$(bx "$probe_dir/alias" -ic 'alias zz_probe')" in
  *zz_probe*) : ;;
  *) bad "mounted bashrc_extra is not applied to interactive shells" ;;
esac
case "$(bx "$probe_dir/alias" -c 'alias zz_probe')" in
  *zz_probe*) bad "bashrc_extra leaked into a non-interactive shell" ;;
esac
out=$(bx "$probe_dir/broken" -ic 'alias zz_broken; echo still-here'); rc=$?
case "$out" in
  *zz_broken*still-here*) [ "$rc" -eq 0 ] || bad "failing bashrc_extra made the shell exit $rc" ;;
  *still-here*) bad "broken bashrc_extra was not sourced (marker alias missing)" ;;
  *) bad "failing or syntactically broken bashrc_extra breaks the interactive shell" ;;
esac
[ "$(bx - -ic 'echo ok')" = "ok" ] || bad "interactive shell with no bashrc_extra mounted is not clean"

# 8. Dev variant: language toolchains must run (label org.orca-fleet.variant=dev).
variant=$(docker image inspect --format '{{ index .Config.Labels "org.orca-fleet.variant" }}' "$img" 2>/dev/null)
if [ "$variant" = "dev" ]; then
  run go version >/dev/null 2>&1 || bad "go version failed"
  run rustc --version >/dev/null 2>&1 || bad "rustc --version failed"
  run cargo --version >/dev/null 2>&1 || bad "cargo --version failed"
  run pyenv --version >/dev/null 2>&1 || bad "pyenv --version failed"
  run npm --version >/dev/null 2>&1 || bad "npm --version failed"
  # Login shells: Debian's /etc/profile resets PATH; /etc/profile.d/orca-dev.sh must restore the toolchains.
  lout=$(run bash -lc 'for t in go python pyenv cargo rustc npm; do command -v "$t" >/dev/null 2>&1 || echo "$t"; done; echo LOGIN_DONE' 2>/dev/null) || true
  case "$lout" in
    *LOGIN_DONE) lmiss=$(printf '%s' "${lout%LOGIN_DONE}" | tr '\n' ' ' | sed 's/ *$//')
                 [ -z "$lmiss" ] || bad "not on PATH in a login shell (bash -l): $lmiss" ;;
    *) bad "login shell (bash -lc) did not run" ;;
  esac
  # pyenv/rustup trees are orca-owned so the agent can install versions/toolchains without root.
  for d in /opt/pyenv /opt/rustup; do
    o=$(run stat -c %U "$d" 2>/dev/null | tr -d '\r')
    [ "$o" = orca ] || bad "$d is owned by '${o}', not orca"
  done
  pyg=$(run pyenv global 2>/dev/null | head -n1 | tr -d '\r')
  pyv=$(run python --version 2>&1) || pyv=""
  if [ -z "$pyg" ] || [ "$pyg" = system ]; then
    bad "pyenv global is not set to a pyenv version (got '${pyg}')"
  else
    case "$pyv" in
      *"$pyg"*) : ;;
      *) bad "python --version ('$pyv') does not match pyenv global '$pyg'" ;;
    esac
  fi
fi

if [ "$fail" -eq 0 ]; then
  echo "PASS: $img"
fi
exit "$fail"
