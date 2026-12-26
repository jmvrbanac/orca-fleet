#!/usr/bin/env bash
# Offline test of the optional per-instance secrets mount in scripts/gen-compose.sh: fixture fleets and secrets
# roots in a temp dir (never /etc). <secrets root>/<name>/secrets (a real directory) is mounted read-only at
# /home/orca/.secrets on orca-<name> only; a symlink or non-directory is rejected; without it the output is
# byte-identical (scripts/testdata/gen-compose-no-docker.golden.yaml). Never starts anything.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
gen="$repo/scripts/gen-compose.sh"
golden="$repo/scripts/testdata/gen-compose-no-docker.golden.yaml"
tmp="$(mktemp -d)" || exit 1; trap 'rm -rf "$tmp"' EXIT
fail=0; chk() { if ! eval "$2"; then echo "FAIL: $1" >&2; fail=1; fi; }
unset FLEET_SECRETS_DIR ORCA_FLEET_SECRETS   # the caller's values must not steer the fixtures

mkfleet() {
  local dir="$1" spec n t; shift
  for spec in "$@"; do
    n="${spec%%:*}"; t="${spec#*:}"
    mkdir -p "$dir/instances/$n"
    echo "# $n" >"$dir/instances/$n/CLAUDE.md"
    printf '# Non-secret.\nTS_EXTRA_ARGS=--advertise-tags=%s\n' "$t" >"$dir/instances/$n/tailscale.env"
  done
}
run_gen() { rm -f "$tmp/out.yaml"; FLEET_SECRETS_DIR="$tmp/sec" "$gen" --fleet "$1" --out "$tmp/out.yaml" 2>"$tmp/err"; }
run_gen_keep() { FLEET_SECRETS_DIR="$tmp/sec" "$gen" --fleet "$1" --out "$tmp/out.yaml" 2>"$tmp/err"; }
svc() { sed -n "/^  $1:\$/,/^\$/p" "$tmp/out.yaml"; }
fleet_std=(alpha:tag:orca-personal beta-2:tag:orca-work-dev gamma:tag:orca-work-prod)
f="$tmp/f"; mkfleet "$f" "${fleet_std[@]}"
line='      - ${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/alpha/secrets:/home/orca/.secrets:ro'
ssh_line='      - ${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/alpha/ssh:/home/orca/.ssh:ro'
# only_alpha: the mount line is once in orca-alpha right after .ssh, and removing it gives the golden output
only_alpha() {
  [ "$(svc orca-alpha | grep -cxF -- "$line")" = 1 ] && [ "$(grep -c '\.secrets' "$tmp/out.yaml")" = 1 ] \
    && [ "$(svc orca-alpha | grep -A1 -xF -- "$ssh_line" | tail -1)" = "$line" ] \
    && grep -vxF -- "$line" "$tmp/out.yaml" | sed "s#$f#@FLEET@#g" | cmp -s - "$golden"
}

# absent_is_byte_identical
mkdir -p "$tmp/sec"
chk "absent_is_byte_identical" 'run_gen "$f" && sed "s#$f#@FLEET@#g" "$tmp/out.yaml" | cmp -s - "$golden"'

# present_only_on_that_orca
mkdir -p "$tmp/sec/alpha/secrets"
chk "present_only_on_that_orca" 'run_gen "$f" && only_alpha'

# orca_fleet_secrets_fallback
chk "orca_fleet_secrets_fallback" 'rm -f "$tmp/out.yaml"; ORCA_FLEET_SECRETS="$tmp/sec" "$gen" --fleet "$f" --out "$tmp/out.yaml" 2>"$tmp/err" && only_alpha'

# fleet_secrets_dir_wins
mkdir "$tmp/empty"
chk "fleet_secrets_dir_wins" 'rm -f "$tmp/out.yaml"; ORCA_FLEET_SECRETS="$tmp/empty" FLEET_SECRETS_DIR="$tmp/sec" "$gen" --fleet "$f" --out "$tmp/out.yaml" 2>"$tmp/err" && only_alpha'

# docker_env_instance
: >"$f/instances/alpha/docker.env"
chk "docker_env_instance" 'run_gen "$f" && [ -n "$(svc dind-alpha)" ] && ! svc dind-alpha | grep -q "\.secrets" && [ "$(svc orca-alpha | grep -cxF -- "$line")" = 1 ]'
rm "$f/instances/alpha/docker.env"

# symlink_rejected, file_rejected
rejected() {
  echo SENTINEL >"$tmp/out.yaml"; cp "$tmp/out.yaml" "$tmp/sentinel"
  ! run_gen_keep "$f" && grep -q "alpha/secrets must be a real directory" "$tmp/err" && cmp -s "$tmp/out.yaml" "$tmp/sentinel"
}
rm -rf "$tmp/sec/alpha/secrets"; mkdir "$tmp/elsewhere"; ln -s "$tmp/elsewhere" "$tmp/sec/alpha/secrets"
chk "symlink_rejected" 'rejected'
rm "$tmp/sec/alpha/secrets"; ln -s /nonexistent "$tmp/sec/alpha/secrets"
chk "symlink_rejected: dangling" 'rejected'
rm "$tmp/sec/alpha/secrets"; : >"$tmp/sec/alpha/secrets"
chk "file_rejected" 'rejected'

# check_fleet_*: scripts/check-fleet.sh guards on the secrets mount (docker compose config only; never starts
# anything; throwaway project name). Mutation tests copy the generated compose, break one property and expect
# check-fleet to FAIL with that property's message.
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
  fc="$tmp/fc"; mkfleet "$fc" "${fleet_std[@]}"
  sc="$tmp/sc"; for n in alpha beta-2 gamma; do
    mkdir -p "$sc/$n/ssh"; chmod 700 "$sc/$n/ssh"; echo "TS_AUTHKEY=tskey-fake" >"$sc/$n/ts.env"; echo "X=fake" >"$sc/$n/tokens.env"
    echo fake >"$sc/$n/ssh/id_fake"; chmod 600 "$sc/$n/ts.env" "$sc/$n/tokens.env" "$sc/$n/ssh/id_fake"; done
  mkdir "$sc/alpha/secrets"; chmod 700 "$sc/alpha/secrets"; echo fake >"$sc/alpha/secrets/token"; chmod 600 "$sc/alpha/secrets/token"
  cfroot="$sc"
  cf() {
    if [ $# -gt 0 ]; then set -- env COMPOSE_FILE="$1"; else set -- env -u COMPOSE_FILE; fi
    "$@" FLEET_DIR="$fc" FLEET_SECRETS_DIR="$cfroot" FLEET_UID="$(id -u)" \
      COMPOSE_PROJECT_NAME=orca-gen-secrets-check "$repo/scripts/check-fleet.sh" >"$tmp/cf.out" 2>&1
  }
  chk "check_fleet_secrets_fleet_passes" 'cf || { cat "$tmp/cf.out" >&2; false; }'
  # compose renders a cleaned path, so an unclean root must not fail the source comparison
  cfroot="$sc/"; chk "check_fleet_secrets_fleet_passes: trailing slash root" 'cf || { cat "$tmp/cf.out" >&2; false; }'
  cfroot="$sc"
  base="$tmp/base.yaml"; FLEET_SECRETS_DIR="$sc" "$gen" --fleet "$fc" --out "$base" 2>/dev/null
  chk "check_fleet_secrets_fleet_passes: generated copy" 'cf "$base" || { cat "$tmp/cf.out" >&2; false; }'
  mutate() {
    local label="$1" msg="$2"; shift 2
    "$@" <"$base" >"$tmp/mut.yaml"
    if cmp -s "$base" "$tmp/mut.yaml"; then echo "FAIL: check_fleet_mutation $label: mutation changed nothing" >&2; fail=1; return; fi
    if cf "$tmp/mut.yaml"; then echo "FAIL: check_fleet_mutation $label: check-fleet passed" >&2; fail=1
    elif ! grep -qF -- "$msg" "$tmp/cf.out"; then echo "FAIL: check_fleet_mutation $label: no '$msg' in:" >&2; sed 's/^/    /' "$tmp/cf.out" >&2; fail=1; fi
  }
  inblk() { sed "/^  $1:\$/,/^\$/{$2}"; }
  # want <service> <instance>: the guard's failure text
  want() { echo "$1 /home/orca/.secrets must be mounted read-only exactly once from $2/secrets (and only when that directory exists)"; }
  mutate secrets_writable "$(want orca-alpha alpha)" inblk orca-alpha 's#/home/orca/.secrets:ro#/home/orca/.secrets#'
  mutate secrets_wrong_instance "$(want orca-alpha alpha)" inblk orca-alpha 's#/alpha/secrets:#/beta-2/secrets:#'
  mutate secrets_wrong_root "$(want orca-alpha alpha)" inblk orca-alpha "s#^      - .*/alpha/secrets:#      - $tmp/other/alpha/secrets:#"
  mutate secrets_named_volume "$(want orca-alpha alpha)" sed -e 's#^      - .*/alpha/secrets:#      - alpha-claude:#'
  mutate secrets_missing_mount "$(want orca-alpha alpha)" inblk orca-alpha '/\.secrets/d'
  mutate secrets_without_directory "$(want orca-beta-2 beta-2)" inblk orca-beta-2 "s#^      - .*/CLAUDE.md:/home/orca/.claude/CLAUDE.md:ro\$#&\n      - $sc/beta-2/secrets:/home/orca/.secrets:ro#"
  mutate secrets_on_ts "ts-alpha mounts /home/orca/.secrets but is not an orca-* service" inblk ts-alpha "0,/^    volumes:/s#^    volumes:.*#&\n      - $sc/alpha/secrets:/home/orca/.secrets:ro#"
else
  echo "SKIP: check_fleet_* (docker compose or jq not installed)"
fi

[ $fail = 0 ] && echo "check-gen-secrets: OK"; exit $fail
