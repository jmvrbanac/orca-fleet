#!/usr/bin/env bash
# Usage: scripts/check-volumes.sh [image]   (default: orca-fleet/golden:latest)
# Proves state in a named volume mounted at /home/orca survives container recreation.
# Uses only a throwaway volume/containers with a unique prefix; always cleans them up.
# Never runs `docker compose down -v` and never touches any other volume.
set -u
img="${1:-orca-fleet/golden:latest}"
p="orca-volcheck-$$-$(date +%s)"
vol="${p}-vol"
c1="${p}-1"
c2="${p}-2"
marker="persist-$p"

cleanup() {
  docker rm -f "$c1" "$c2" >/dev/null 2>&1
  docker volume rm "$vol" >/dev/null 2>&1
}
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

docker volume create "$vol" >/dev/null || fail "could not create volume"
# VOLCHECK_SKIP_WRITE=1 skips writing the marker (negative test: the script must then FAIL).
write_cmd="mkdir -p /home/orca/.config/orca && echo '$marker' > /home/orca/.config/orca/marker"
[ "${VOLCHECK_SKIP_WRITE:-}" = 1 ] && write_cmd="mkdir -p /home/orca/.config/orca"
docker run --name "$c1" --entrypoint sh -v "$vol:/home/orca" "$img" -c "$write_cmd" \
  || fail "could not write marker"
docker rm "$c1" >/dev/null

# Recreate: brand-new container, same volume.
out=$(docker run --name "$c2" --entrypoint cat -v "$vol:/home/orca" "$img" /home/orca/.config/orca/marker 2>&1) \
  || fail "marker unreadable after recreate: $out"
[ "$out" = "$marker" ] || fail "marker mismatch after recreate: '$out'"

echo "PASS: marker survived container recreation in volume $vol"
