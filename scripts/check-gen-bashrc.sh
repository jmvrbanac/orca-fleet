#!/usr/bin/env bash
# Offline test of the optional per-instance bashrc_extra mount in scripts/gen-compose.sh: fixture fleets in a
# temp dir. instances/<name>/bashrc_extra (regular file) is mounted read-only at /etc/orca/bashrc_extra on
# orca-<name> only; a directory or dangling symlink is rejected; a fleet without the file generates
# byte-identical output (scripts/testdata/gen-compose-no-docker.golden.yaml). Never starts anything.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
gen="$repo/scripts/gen-compose.sh"
golden="$repo/scripts/testdata/gen-compose-no-docker.golden.yaml"
tmp="$(mktemp -d)" || exit 1; trap 'rm -rf "$tmp"' EXIT
export FLEET_SECRETS_DIR="$tmp/nosecrets"   # never read the host's /etc/orca-fleet
fail=0; chk() { if ! eval "$2"; then echo "FAIL: $1" >&2; fail=1; fi; }

mkfleet() {
  local dir="$1" spec n t; shift
  for spec in "$@"; do
    n="${spec%%:*}"; t="${spec#*:}"
    mkdir -p "$dir/instances/$n"
    echo "# $n" >"$dir/instances/$n/CLAUDE.md"
    printf '# Non-secret.\nTS_EXTRA_ARGS=--advertise-tags=%s\n' "$t" >"$dir/instances/$n/tailscale.env"
  done
}
run_gen() { rm -f "$tmp/out.yaml"; "$gen" --fleet "$1" --out "$tmp/out.yaml" 2>"$tmp/err"; }
run_gen_keep() { "$gen" --fleet "$1" --out "$tmp/out.yaml" 2>"$tmp/err"; }
svc() { sed -n "/^  $1:\$/,/^\$/p" "${2:-$tmp/out.yaml}"; }
fleet_std=(alpha:tag:orca-personal beta-2:tag:orca-work-dev gamma:tag:orca-work-prod)

# no_bashrc_is_byte_identical
f="$tmp/f0"; mkfleet "$f" "${fleet_std[@]}"
run_gen "$f"; cp "$tmp/out.yaml" "$tmp/nofile.yaml"
chk "no_bashrc_is_byte_identical" 'sed "s#$f#@FLEET@#g" "$tmp/nofile.yaml" | cmp -s - "$golden"'
chk "no_bashrc_is_byte_identical: no bashrc_extra" '! grep -q bashrc_extra "$tmp/nofile.yaml"'

# with_bashrc_exact_mount
f="$tmp/f1"; mkfleet "$f" "${fleet_std[@]}"; echo "alias ll='ls -l'" >"$f/instances/alpha/bashrc_extra"
chk "with_bashrc_exact_mount: generates" 'run_gen "$f"'
line="      - $f/instances/alpha/bashrc_extra:/etc/orca/bashrc_extra:ro"
chk "with_bashrc_exact_mount: exactly once on orca-alpha" '[ "$(svc orca-alpha | grep -cxF -- "$line")" = 1 ] && [ "$(grep -c bashrc_extra "$tmp/out.yaml")" = 1 ]'
chk "with_bashrc_exact_mount: right after CLAUDE.md line" 'svc orca-alpha | grep -A1 -xF -- "      - $f/instances/alpha/CLAUDE.md:/home/orca/.claude/CLAUDE.md:ro" | tail -1 | grep -qxF -- "$line"'
chk "with_bashrc_exact_mount: not on beta-2 or ts-*" '! svc orca-beta-2 | grep -q bashrc_extra && ! svc ts-alpha | grep -q bashrc_extra && ! svc ts-beta-2 | grep -q bashrc_extra && ! svc ts-gamma | grep -q bashrc_extra'
chk "with_bashrc_exact_mount: other instances unchanged" 'for s in orca-beta-2 orca-gamma ts-alpha ts-beta-2 ts-gamma; do [ "$(svc $s | sed "s#$f#@F@#g")" = "$(svc $s "$tmp/nofile.yaml" | sed "s#$tmp/f0#@F@#g")" ] || exit 1; done'

# empty_file_still_mounted
f="$tmp/f2"; mkfleet "$f" "${fleet_std[@]}"; : >"$f/instances/alpha/bashrc_extra"
chk "empty_file_still_mounted" 'run_gen "$f" && svc orca-alpha | grep -qF "/etc/orca/bashrc_extra:ro"'

# directory_rejected
f="$tmp/f3"; mkfleet "$f" "${fleet_std[@]}"; mkdir "$f/instances/alpha/bashrc_extra"
echo SENTINEL-directory_rejected >"$tmp/out.yaml"; cp "$tmp/out.yaml" "$tmp/sentinel"
chk "directory_rejected" '! run_gen_keep "$f" && grep -q "instances/alpha/bashrc_extra must be a regular file" "$tmp/err" && cmp -s "$tmp/out.yaml" "$tmp/sentinel"'

# dangling_symlink_rejected
f="$tmp/f4"; mkfleet "$f" "${fleet_std[@]}"; ln -s /nonexistent "$f/instances/alpha/bashrc_extra"
echo SENTINEL-dangling_symlink_rejected >"$tmp/out.yaml"; cp "$tmp/out.yaml" "$tmp/sentinel"
chk "dangling_symlink_rejected" '! run_gen_keep "$f" && grep -q "instances/alpha/bashrc_extra must be a regular file" "$tmp/err" && cmp -s "$tmp/out.yaml" "$tmp/sentinel"'

# docker_and_bashrc_same_instance
f="$tmp/f6"; mkfleet "$f" "${fleet_std[@]}"; echo "# x" >"$f/instances/alpha/bashrc_extra"; : >"$f/instances/alpha/docker.env"
chk "docker_and_bashrc: generates" 'run_gen "$f"'
chk "docker_and_bashrc: one mount on orca-alpha only" '[ "$(svc orca-alpha | grep -c bashrc_extra)" = 1 ] && [ "$(grep -c bashrc_extra "$tmp/out.yaml")" = 1 ]'
chk "docker_and_bashrc: dind-alpha intact, no bashrc_extra" '[ -n "$(svc dind-alpha)" ] && ! svc dind-alpha | grep -q bashrc_extra && svc dind-alpha | grep -q "<<: \*dind"'
chk "docker_and_bashrc: blank-line terminators" 'for s in orca-alpha dind-alpha; do [ -z "$(svc $s | tail -1)" ] || exit 1; done; [ "$(svc orca-alpha | grep -c "^\$")" = 1 ]'
cp "$tmp/out.yaml" "$tmp/dockerbashrc.yaml"
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  sec6="$tmp/secrets6"; for n in alpha beta-2 gamma; do mkdir -p "$sec6/$n/ssh"; : >"$sec6/$n/ts.env"; : >"$sec6/$n/tokens.env"; done
  chk "docker_and_bashrc: compose config valid" 'ORCA_FLEET_SECRETS="$sec6" COMPOSE_FILE="$tmp/dockerbashrc.yaml" docker compose -p orca-gen-bashrc-check --project-directory "$repo" config --no-env-resolution >"$tmp/cfg6" 2>&1 || { cat "$tmp/cfg6" >&2; false; }'
fi

# valid_yaml (docker compose config only; never starts anything)
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  f="$tmp/f5"; mkfleet "$f" "${fleet_std[@]}"; echo "# x" >"$f/instances/alpha/bashrc_extra"
  sec="$tmp/secrets"; for n in alpha beta-2 gamma; do mkdir -p "$sec/$n/ssh"; : >"$sec/$n/ts.env"; : >"$sec/$n/tokens.env"; done
  run_gen "$f"
  chk "valid_yaml" 'ORCA_FLEET_SECRETS="$sec" COMPOSE_FILE="$tmp/out.yaml" docker compose -p orca-gen-bashrc-check --project-directory "$repo" config --no-env-resolution >"$tmp/cfg" 2>&1 || { cat "$tmp/cfg" >&2; false; }'
else
  echo "SKIP: valid_yaml (docker compose not installed)"
fi

# check_fleet_*: scripts/check-fleet.sh guards on the bashrc_extra mount (docker compose config only; never
# starts anything; throwaway project name; AppArmor preflight off via a fixture file). Mutation tests copy the
# generated compose, break one property and expect check-fleet to FAIL with that property's message.
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
  fc="$tmp/fc"; mkfleet "$fc" "${fleet_std[@]}"; echo "alias ll='ls -l'" >"$fc/instances/alpha/bashrc_extra"
  sc="$tmp/sc"; for n in alpha beta-2 gamma; do
    mkdir -p "$sc/$n/ssh"; chmod 700 "$sc/$n/ssh"; echo "TS_AUTHKEY=tskey-fake" >"$sc/$n/ts.env"; echo "X=fake" >"$sc/$n/tokens.env"
    echo fake >"$sc/$n/ssh/id_fake"; chmod 600 "$sc/$n/ts.env" "$sc/$n/tokens.env" "$sc/$n/ssh/id_fake"; done
  echo N >"$tmp/aa-off"
  cf() {
    if [ $# -gt 0 ]; then set -- env COMPOSE_FILE="$1"; else set -- env; fi
    "$@" FLEET_DIR="$fc" FLEET_SECRETS_DIR="$sc" FLEET_UID="$(id -u)" APPARMOR_ENABLED_FILE="$tmp/aa-off" \
      COMPOSE_PROJECT_NAME=orca-gen-bashrc-check "$repo/scripts/check-fleet.sh" >"$tmp/cf.out" 2>&1
  }
  chk "check_fleet_bashrc_fleet_passes" 'cf || { cat "$tmp/cf.out" >&2; false; }'
  base="$tmp/base.yaml"; "$gen" --fleet "$fc" --out "$base" 2>/dev/null
  chk "check_fleet_bashrc_fleet_passes: generated copy" 'cf "$base" || { cat "$tmp/cf.out" >&2; false; }'
  mutate() {
    local label="$1" msg="$2"; shift 2
    "$@" <"$base" >"$tmp/mut.yaml"
    if cmp -s "$base" "$tmp/mut.yaml"; then echo "FAIL: check_fleet_mutation $label: mutation changed nothing" >&2; fail=1; return; fi
    if cf "$tmp/mut.yaml"; then echo "FAIL: check_fleet_mutation $label: check-fleet passed" >&2; fail=1
    elif ! grep -qF -- "$msg" "$tmp/cf.out"; then echo "FAIL: check_fleet_mutation $label: no '$msg' in:" >&2; sed 's/^/    /' "$tmp/cf.out" >&2; fail=1; fi
  }
  inblk() { sed "/^  $1:\$/,/^\$/{$2}"; }
  mline="      - $fc/instances/alpha/bashrc_extra:/etc/orca/bashrc_extra"
  mutate bashrc_writable "orca-alpha /etc/orca/bashrc_extra not mounted :ro" inblk orca-alpha 's#/etc/orca/bashrc_extra:ro#/etc/orca/bashrc_extra#'
  mutate bashrc_on_ts "ts-alpha mounts /etc/orca/bashrc_extra but is not an orca-* service" inblk ts-alpha "0,/^    volumes:/s#^    volumes:.*#&\n$mline:ro#"
  fcd="$tmp/fcd"; mkfleet "$fcd" "${fleet_std[@]}"; echo "# x" >"$fcd/instances/alpha/bashrc_extra"; : >"$fcd/instances/alpha/docker.env"
  mexp="must be mounted exactly once from instances/"
  # compose collapses an identical duplicate mount and lets a later same-target entry win silently, so "twice"
  # is exercised as a second entry with another source: the resolved config then names the wrong file.
  mutate bashrc_duplicate_target "orca-alpha /etc/orca/bashrc_extra $mexp""alpha/bashrc_extra" inblk orca-alpha "s#^$mline:ro\$#&\n      - $fc/instances/alpha/bashrc_extra.dup:/etc/orca/bashrc_extra:ro#"
  mutate bashrc_wrong_source "orca-alpha /etc/orca/bashrc_extra $mexp""alpha/bashrc_extra" inblk orca-alpha 's#/instances/alpha/bashrc_extra:#/instances/beta-2/bashrc_extra:#'
  mutate bashrc_missing_mount "orca-alpha /etc/orca/bashrc_extra $mexp""alpha/bashrc_extra" inblk orca-alpha '/bashrc_extra/d'
  mutate bashrc_without_file "orca-beta-2 /etc/orca/bashrc_extra $mexp""beta-2/bashrc_extra" inblk orca-beta-2 's#^      - .*/CLAUDE.md:/home/orca/.claude/CLAUDE.md:ro$#&\n      - '"$fc"'/instances/beta-2/bashrc_extra:/etc/orca/bashrc_extra:ro#'
  # dind-alpha mutation: needs the docker.env + bashrc fixture as base
  fc_save="$fc"; fc="$fcd"; base="$tmp/base-dind.yaml"; "$gen" --fleet "$fcd" --out "$base" 2>/dev/null
  dline="      - $fcd/instances/alpha/bashrc_extra:/etc/orca/bashrc_extra:ro"
  mutate bashrc_on_dind "dind-alpha mounts /etc/orca/bashrc_extra but is not an orca-* service" inblk dind-alpha "0,/^    volumes:/s#^    volumes:.*#&\n$dline#"
  fc="$fc_save"
else
  echo "SKIP: check_fleet_* (docker compose or jq not installed)"
fi

[ $fail = 0 ] && echo "check-gen-bashrc: OK"; exit $fail
