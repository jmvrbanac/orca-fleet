#!/usr/bin/env bash
# Offline test of scripts/ensure-image.sh using a fake `docker` on PATH (no docker needed).
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)" || exit 1; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/repo/scripts" "$tmp/repo/image"
cp "$repo/scripts/ensure-image.sh" "$repo/scripts/image-ref.sh" "$repo/scripts/fleet-dir.sh" "$tmp/repo/scripts/"
cat >"$tmp/bin/docker" <<'EOT'
#!/usr/bin/env bash
echo "$*" >>"$FAKE_LOG"
if [ "$1 $2" = "image inspect" ]; then grep -qx "$3" "$FAKE_HAVE" 2>/dev/null; exit $?; fi
if [ "$1" = build ]; then for a in "$@"; do last="$a"; done; :; fi
exit 0
EOT
chmod +x "$tmp/bin/docker"
export PATH="$tmp/bin:$PATH" FAKE_LOG="$tmp/log" FAKE_HAVE="$tmp/have"
# update.sh exports FLEET_DIR (the real fleet) to check-all.sh; the cases below must not see its image files.
export FLEET_DIR="$tmp/nofleet"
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
# --- every image in use (fleet instances' image files) ---
mkfleet() { rm -rf "$tmp/fleet"; mkdir -p "$tmp/fleet/instances/a" "$tmp/fleet/instances/b" "$tmp/fleet/instances/c"; }
mkfleet; echo orca-fleet/dev:latest >"$tmp/fleet/instances/a/image"; echo orca-fleet/dev:latest >"$tmp/fleet/instances/b/image"
ARGS=(--print-images); : >"$FAKE_HAVE"
out="$(env -u ORCA_IMAGE FLEET_DIR="$tmp/nofleet" bash "$tmp/repo/scripts/ensure-image.sh" --print-images 2>/dev/null)"; rc=$?
chk "print-images: no fleet prints default only" '[ "$out" = "orca-fleet/golden:latest" ] && [ $rc = 0 ]'
out="$(env -u ORCA_IMAGE FLEET_DIR="$tmp/fleet" bash "$tmp/repo/scripts/ensure-image.sh" --print-images 2>/dev/null)"
chk "print-images: lists dev once for two instances" '[ "$out" = "orca-fleet/golden:latest
orca-fleet/dev:latest" ]'
echo zeta:1 >"$tmp/fleet/instances/c/image"; echo alpha:1 >"$tmp/fleet/instances/b/image"
out="$(env -u ORCA_IMAGE FLEET_DIR="$tmp/fleet" bash "$tmp/repo/scripts/ensure-image.sh" --print-images 2>/dev/null)"
chk "print-images: default first then sorted" '[ "$out" = "orca-fleet/golden:latest
alpha:1
orca-fleet/dev:latest
zeta:1" ]'
mkfleet; echo orca-fleet/dev:latest >"$tmp/fleet/instances/a/image"; ARGS=()
echo orca-fleet/golden:latest >"$FAKE_HAVE"
run FLEET_DIR="$tmp/fleet" ORCA_IMAGE_SOURCE=ghcr
chk "dev via ghcr pulls orca-fleet-dev and tags orca-fleet/dev:latest" 'grep -q "^pull ghcr.io/jmvrbanac/orca-fleet-dev:latest" "$FAKE_LOG" && grep -q "^tag ghcr.io/jmvrbanac/orca-fleet-dev:latest orca-fleet/dev:latest" "$FAKE_LOG"'
run FLEET_DIR="$tmp/fleet" ORCA_IMAGE_SOURCE=local
chk "dev via local builds Dockerfile.dev FROM base" 'grep -q "^build -f .*image/Dockerfile.dev --build-arg BASE=orca-fleet/golden:latest -t orca-fleet/dev:latest" "$FAKE_LOG"'
: >"$FAKE_HAVE"; run FLEET_DIR="$tmp/fleet" ORCA_IMAGE_SOURCE=local
chk "local: base built before dev" '[ "$(grep -n "^build" "$FAKE_LOG" | head -1 | grep -c golden:latest)" = 1 ] && grep -q "Dockerfile.dev" "$FAKE_LOG"'
echo orca-fleet/golden:latest >"$FAKE_HAVE"; echo orca-fleet/dev:latest >>"$FAKE_HAVE"
run FLEET_DIR="$tmp/fleet" ORCA_IMAGE_SOURCE=local
chk "dev present: no build" '! grep -q "^build" "$FAKE_LOG"'
ARGS=(--rebuild); run FLEET_DIR="$tmp/fleet" ORCA_IMAGE_SOURCE=ghcr
chk "--rebuild, dev present, ghcr: re-pulls orca-fleet-dev and tags it" 'grep -q "^pull ghcr.io/jmvrbanac/orca-fleet-dev:latest" "$FAKE_LOG" && grep -q "^tag ghcr.io/jmvrbanac/orca-fleet-dev:latest orca-fleet/dev:latest" "$FAKE_LOG" && ! grep -q "^build" "$FAKE_LOG" && [ "$(cat $tmp/rc)" = 0 ]'
run FLEET_DIR="$tmp/fleet" ORCA_IMAGE_SOURCE=local
chk "--rebuild, dev present, local: rebuilds Dockerfile.dev FROM base" 'grep -q "^build -f .*image/Dockerfile.dev --build-arg BASE=orca-fleet/golden:latest -t orca-fleet/dev:latest" "$FAKE_LOG" && ! grep -q "^pull" "$FAKE_LOG" && [ "$(cat $tmp/rc)" = 0 ]'
ARGS=()
# ORCA_IMAGE naming the dev image is the dev image: never built from Dockerfile.custom (which exists here).
[ -f "$tmp/repo/image/Dockerfile.custom" ] || touch "$tmp/repo/image/Dockerfile.custom"; echo orca-fleet/golden:latest >"$FAKE_HAVE"; mkfleet
run FLEET_DIR="$tmp/fleet" ORCA_IMAGE=orca-fleet/dev:latest ORCA_IMAGE_SOURCE=local
chk "ORCA_IMAGE=orca-fleet/dev:latest: built from Dockerfile.dev, not Dockerfile.custom" 'grep -q "Dockerfile.dev .*-t orca-fleet/dev:latest" "$FAKE_LOG" && ! grep -q "Dockerfile.custom" "$FAKE_LOG" && [ "$(cat $tmp/rc)" = 0 ]'
mkfleet; echo orca-fleet/golden:latest >"$FAKE_HAVE"
run FLEET_DIR="$tmp/fleet" ORCA_IMAGE_SOURCE=ghcr
chk "no instance image: dev never pulled" '! grep -q "orca-fleet-dev" "$FAKE_LOG"'
echo other/thing:1 >"$tmp/fleet/instances/a/image"
run FLEET_DIR="$tmp/fleet"
chk "unknown image missing: exit 1 with hint" '[ "$(cat $tmp/rc)" = 1 ] && grep -q "docs/upgrade.md" "$tmp/err" && grep -q "other/thing:1" "$tmp/err"'
echo other/thing:1 >>"$FAKE_HAVE"
run FLEET_DIR="$tmp/fleet"
chk "unknown image present: ok, no build" '[ "$(cat $tmp/rc)" = 0 ] && ! grep -q "^build" "$FAKE_LOG"'
echo orca-fleet/dev:latest >"$tmp/fleet/instances/a/image"; echo orca-fleet/golden:latest >"$FAKE_HAVE"; echo mine:1 >>"$FAKE_HAVE"
run FLEET_DIR="$tmp/fleet" ORCA_IMAGE=mine:1 ORCA_IMAGE_SOURCE=local
chk "ORCA_IMAGE custom + dev: both ensured" 'grep -q "Dockerfile.dev .*-t orca-fleet/dev:latest" "$FAKE_LOG" && [ "$(cat $tmp/rc)" = 0 ]'
rm -f "$tmp/repo/image/Dockerfile.custom"; echo orca-fleet/golden:latest >"$FAKE_HAVE"
run FLEET_DIR="$tmp/fleet" ORCA_IMAGE=mine:1 ORCA_IMAGE_SOURCE=local
chk "custom missing + dev: custom still fails" '[ "$(cat $tmp/rc)" = 1 ] && grep -q "Dockerfile.custom" "$tmp/err"'
[ $fail = 0 ] && echo "check-ensure-image: OK"; exit $fail
