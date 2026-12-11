#!/usr/bin/env bash
# Offline test of scripts/ensure-image.sh using a fake `docker` on PATH (no docker needed).
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)" || exit 1; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/repo/scripts" "$tmp/repo/image"
cp "$repo/scripts/ensure-image.sh" "$tmp/repo/scripts/"
cat >"$tmp/bin/docker" <<'EOT'
#!/usr/bin/env bash
echo "$*" >>"$FAKE_LOG"
if [ "$1 $2" = "image inspect" ]; then grep -qx "$3" "$FAKE_HAVE" 2>/dev/null; exit $?; fi
if [ "$1" = build ]; then for a in "$@"; do last="$a"; done; :; fi
exit 0
EOT
chmod +x "$tmp/bin/docker"
export PATH="$tmp/bin:$PATH" FAKE_LOG="$tmp/log" FAKE_HAVE="$tmp/have"
run() { : >"$FAKE_LOG"; env -u ORCA_IMAGE ORCA_IMAGE_SOURCE=local "$@" bash "$tmp/repo/scripts/ensure-image.sh" "${ARGS[@]}" >/dev/null 2>"$tmp/err"; echo $? >"$tmp/rc"; }
fail=0; chk() { if ! eval "$2"; then echo "FAIL: $1" >&2; fail=1; fi; }
ARGS=(); : >"$FAKE_HAVE"
run; chk "builds base when missing" 'grep -q "^build -t orca-fleet/golden:latest" "$FAKE_LOG"'
echo orca-fleet/golden:latest >"$FAKE_HAVE"
run; chk "no build when base present" '! grep -q "^build" "$FAKE_LOG" && [ "$(cat $tmp/rc)" = 0 ]'
ARGS=(--rebuild); run; chk "--rebuild rebuilds base with --pull" 'grep -q "^build --pull -t orca-fleet/golden:latest" "$FAKE_LOG"'
ARGS=(); run ORCA_IMAGE=mine:1; chk "custom without Dockerfile.custom fails with a hint" '[ "$(cat $tmp/rc)" = 1 ] && grep -q "Dockerfile.custom" "$tmp/err"'
touch "$tmp/repo/image/Dockerfile.custom"
run ORCA_IMAGE=mine:1; chk "custom built FROM base" 'grep -q "BASE=orca-fleet/golden:latest -t mine:1" "$FAKE_LOG"'
echo mine:1 >>"$FAKE_HAVE"
run ORCA_IMAGE=mine:1; chk "custom present: no build" '! grep -q "^build" "$FAKE_LOG"'
echo "ORCA_IMAGE=mine:2" >"$tmp/repo/.env"
run; chk ".env ORCA_IMAGE is honoured" 'grep -q -- "-t mine:2" "$FAKE_LOG"'
ARGS=(--print-image); run ORCA_IMAGE=x:1; chk "--print-image prints and builds nothing" '[ "$(cat $tmp/err)" = "" ] && ! grep -q "^build" "$FAKE_LOG"'
rm -f "$tmp/repo/.env"; : >"$FAKE_HAVE"; ARGS=()
runraw() { : >"$FAKE_LOG"; env -u ORCA_IMAGE -u ORCA_IMAGE_SOURCE "$@" bash "$tmp/repo/scripts/ensure-image.sh" "${ARGS[@]}" >/dev/null 2>"$tmp/err"; echo $? >"$tmp/rc"; }
runraw; chk "default source is ghcr: pulls, no build" 'grep -q "^pull ghcr.io" "$FAKE_LOG" && ! grep -q "^build" "$FAKE_LOG"'
echo "ORCA_IMAGE_SOURCE=local" >"$tmp/repo/.env"; ARGS=(--rebuild); runraw; chk "local via .env builds, no pull" 'grep -q "^build --pull" "$FAKE_LOG" && ! grep -q "^pull" "$FAKE_LOG"'
rm -f "$tmp/repo/.env"; ARGS=()
run ORCA_IMAGE_SOURCE=ghcr; chk "ghcr: pulls and tags base when missing, no build" 'grep -q "^pull ghcr.io/jmvrbanac/orca-fleet:latest" "$FAKE_LOG" && grep -q "^tag ghcr.io/jmvrbanac/orca-fleet:latest orca-fleet/golden:latest" "$FAKE_LOG" && ! grep -q "^build" "$FAKE_LOG"'
echo orca-fleet/golden:latest >"$FAKE_HAVE"
run ORCA_IMAGE_SOURCE=ghcr; chk "ghcr: base present, no pull" '! grep -q "^pull" "$FAKE_LOG"'
ARGS=(--rebuild); run ORCA_IMAGE_SOURCE=ghcr; chk "ghcr: --rebuild pulls, does not build" 'grep -q "^pull" "$FAKE_LOG" && ! grep -q "^build" "$FAKE_LOG"'
echo "ORCA_IMAGE_SOURCE=ghcr" >"$tmp/repo/.env"; ARGS=(--rebuild); runraw; chk "ghcr: .env ORCA_IMAGE_SOURCE honoured" 'grep -q "^pull" "$FAKE_LOG"'
rm -f "$tmp/repo/.env"; ARGS=(--rebuild); run ORCA_IMAGE_SOURCE=bogus; chk "bad ORCA_IMAGE_SOURCE rejected, nothing run" '[ "$(cat $tmp/rc)" = 2 ] && ! grep -qE "^(build|pull)" "$FAKE_LOG"'
# A failing pull must fail, not fall back to a local build.
sed -i 's/^exit 0$/[ "$1" = pull ] \&\& [ -n "${FAKE_PULL_FAIL:-}" ] \&\& exit 1\nexit 0/' "$tmp/bin/docker"
run ORCA_IMAGE_SOURCE=ghcr FAKE_PULL_FAIL=1; chk "ghcr: failed pull fails without a local build" '[ "$(cat $tmp/rc)" = 1 ] && ! grep -q "^build" "$FAKE_LOG"'
[ $fail = 0 ] && echo "check-ensure-image: OK"; exit $fail
