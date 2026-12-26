#!/usr/bin/env bash
# Offline test of the optional per-instance `image` file in scripts/gen-compose.sh: fixture fleets in a temp
# dir. instances/<name>/image overrides the image of orca-<name> only; invalid content is rejected with an
# error naming the file and the output left untouched; a fleet without the file generates byte-identical
# output (scripts/testdata/gen-compose-no-docker.golden.yaml). Never starts anything.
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

# no_image_is_byte_identical
f="$tmp/f0"; mkfleet "$f" "${fleet_std[@]}"
run_gen "$f"; cp "$tmp/out.yaml" "$tmp/nofile.yaml"
chk "no_image_is_byte_identical" 'sed "s#$f#@FLEET@#g" "$tmp/nofile.yaml" | cmp -s - "$golden"'

# image_override_exact
f="$tmp/f1"; mkfleet "$f" "${fleet_std[@]}"; echo "orca-fleet/dev:latest" >"$f/instances/alpha/image"
chk "image_override_exact: generates" 'run_gen "$f"'
line="    image: orca-fleet/dev:latest"
chk "image_override_exact: once, in orca-alpha" '[ "$(svc orca-alpha | grep -cxF -- "$line")" = 1 ] && [ "$(grep -cxF -- "$line" "$tmp/out.yaml")" = 1 ]'
chk "image_override_exact: right after <<: *orca" 'svc orca-alpha | grep -A1 -xF -- "    <<: *orca" | tail -1 | grep -qxF -- "$line"'
chk "image_override_exact: absent from ts-*, other orca-*" '! svc ts-alpha | grep -q "image:" && ! svc ts-beta-2 | grep -q "image:" && ! svc orca-beta-2 | grep -q "image:" && ! svc orca-gamma | grep -q "image:"'
chk "image_override_exact: other services unchanged" '( for s in orca-beta-2 orca-gamma ts-alpha ts-beta-2 ts-gamma; do [ "$(svc $s | sed "s#$f#@F@#g")" = "$(svc $s "$tmp/nofile.yaml" | sed "s#$tmp/f0#@F@#g")" ] || exit 1; done )'

# comments_blank_and_crlf_accepted
f="$tmp/f2"; mkfleet "$f" "${fleet_std[@]}"; printf '# dev image\r\n\r\n  \r\nregistry.example.com:5000/team/dev@sha256:abc123\r\n\r\n# end\r\n' >"$f/instances/alpha/image"
chk "comments_blank_and_crlf_accepted" 'run_gen "$f" && svc orca-alpha | grep -qxF "    image: registry.example.com:5000/team/dev@sha256:abc123"'

# invalid contents: rejected, names the file, output untouched
badcase() {
  local label="$1" content="$2" f="$tmp/f_$1"
  mkfleet "$f" "${fleet_std[@]}"; printf -- "$content" >"$f/instances/alpha/image"
  echo "SENTINEL-$label" >"$tmp/out.yaml"; cp "$tmp/out.yaml" "$tmp/sentinel"
  chk "$label" '! run_gen_keep "$f" && grep -q "instances/alpha/image" "$tmp/err" && cmp -s "$tmp/out.yaml" "$tmp/sentinel"'
}
badcase empty_rejected ''
badcase comments_only_rejected '# nothing\n\n'
badcase two_values_rejected 'a/b:1\nc/d:2\n'
badcase space_in_value_rejected 'orca fleet/dev:latest\n'
badcase bad_start_char_rejected '-orca/dev:latest\n'

# directory_rejected
f="$tmp/f3"; mkfleet "$f" "${fleet_std[@]}"; mkdir "$f/instances/alpha/image"
echo SENTINEL-directory_rejected >"$tmp/out.yaml"; cp "$tmp/out.yaml" "$tmp/sentinel"
chk "directory_rejected" '! run_gen_keep "$f" && grep -q "instances/alpha/image must be a regular file" "$tmp/err" && cmp -s "$tmp/out.yaml" "$tmp/sentinel"'

# dangling_symlink_rejected
f="$tmp/f4"; mkfleet "$f" "${fleet_std[@]}"; ln -s /nonexistent "$f/instances/alpha/image"
echo SENTINEL-dangling_symlink_rejected >"$tmp/out.yaml"; cp "$tmp/out.yaml" "$tmp/sentinel"
chk "dangling_symlink_rejected" '! run_gen_keep "$f" && grep -q "instances/alpha/image must be a regular file" "$tmp/err" && cmp -s "$tmp/out.yaml" "$tmp/sentinel"'

# docker_and_image_same_instance
f="$tmp/f6"; mkfleet "$f" "${fleet_std[@]}"; echo "orca-fleet/dev:latest" >"$f/instances/alpha/image"; : >"$f/instances/alpha/docker.env"
chk "docker_and_image: generates" 'run_gen "$f"'
chk "docker_and_image: override only on orca-alpha" '[ "$(svc orca-alpha | grep -c "^    image:")" = 1 ] && [ "$(grep -c "^    image:" "$tmp/out.yaml")" = 1 ]'
chk "docker_and_image: dind-alpha has no image:" '[ -n "$(svc dind-alpha)" ] && ! svc dind-alpha | grep -q "image:" && svc dind-alpha | grep -q "<<: \*dind"'
cp "$tmp/out.yaml" "$tmp/dockerimage.yaml"

# valid_yaml (docker compose config only; never starts anything)
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  sec="$tmp/secrets"; for n in alpha beta-2 gamma; do mkdir -p "$sec/$n/ssh"; : >"$sec/$n/ts.env"; : >"$sec/$n/tokens.env"; done
  chk "valid_yaml" 'ORCA_FLEET_SECRETS="$sec" COMPOSE_FILE="$tmp/dockerimage.yaml" docker compose -p orca-gen-image-check --project-directory "$repo" config --no-env-resolution >"$tmp/cfg" 2>&1 || { cat "$tmp/cfg" >&2; false; }'
else
  echo "SKIP: valid_yaml (docker compose not installed)"
fi

# check_fleet_*: scripts/check-fleet.sh compares each orca-* image with instances/<n>/image (or the default
# image when absent). docker compose config only; never starts anything; AppArmor preflight off via a fixture.
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
  fc="$tmp/fc"; mkfleet "$fc" "${fleet_std[@]}"; echo "orca-fleet/dev:latest" >"$fc/instances/alpha/image"
  sc="$tmp/sc"; for n in alpha beta-2 gamma; do
    mkdir -p "$sc/$n/ssh"; chmod 700 "$sc/$n/ssh"; echo "TS_AUTHKEY=tskey-fake" >"$sc/$n/ts.env"; echo "X=fake" >"$sc/$n/tokens.env"
    echo fake >"$sc/$n/ssh/id_fake"; chmod 600 "$sc/$n/ts.env" "$sc/$n/tokens.env" "$sc/$n/ssh/id_fake"; done
  echo N >"$tmp/aa-off"
  defimg="$("$repo/scripts/ensure-image.sh" --print-image)"   # env, else <repo>/.env, else the base (as check-fleet)
  cf() {
    if [ $# -gt 0 ]; then set -- env COMPOSE_FILE="$1"; else set -- env; fi
    "$@" FLEET_DIR="$fc" FLEET_SECRETS_DIR="$sc" FLEET_UID="$(id -u)" APPARMOR_ENABLED_FILE="$tmp/aa-off" \
      COMPOSE_PROJECT_NAME=orca-gen-image-check "$repo/scripts/check-fleet.sh" >"$tmp/cf.out" 2>&1
  }
  chk "check_fleet_image_fleet_passes" 'cf || { cat "$tmp/cf.out" >&2; false; }'
  base="$tmp/base.yaml"; "$gen" --fleet "$fc" --out "$base" 2>/dev/null
  chk "check_fleet_image_fleet_passes: generated copy" 'cf "$base" || { cat "$tmp/cf.out" >&2; false; }'
  mutate() {
    local label="$1" msg="$2"; shift 2
    "$@" <"$base" >"$tmp/mut.yaml"
    if cmp -s "$base" "$tmp/mut.yaml"; then echo "FAIL: check_fleet_mutation $label: mutation changed nothing" >&2; fail=1; return; fi
    if cf "$tmp/mut.yaml"; then echo "FAIL: check_fleet_mutation $label: check-fleet passed" >&2; fail=1
    elif ! grep -qF -- "$msg" "$tmp/cf.out"; then echo "FAIL: check_fleet_mutation $label: no '$msg' in:" >&2; sed 's/^/    /' "$tmp/cf.out" >&2; fail=1; fi
  }
  inblk() { sed "/^  $1:\$/,/^\$/{$2}"; }
  mutate image_wrong_on_instance "orca-alpha image orca-fleet/other:1 does not match instances/alpha/image (orca-fleet/dev:latest)" inblk orca-alpha 's#^    image: .*#    image: orca-fleet/other:1#'
  mutate image_on_instance_without_file "orca-beta-2 image orca-fleet/dev:latest is not the default image ($defimg)" inblk orca-beta-2 's#^    <<: \*orca$#&\n    image: orca-fleet/dev:latest#'
  # check_fleet_default_image_from_dotenv: ORCA_IMAGE set only in <repo>/.env (not exported). docker compose
  # (--project-directory <repo>) applies it, so check-fleet's default image must come from it too. A copy of
  # scripts/ in a temp "repo" holds the fixture .env, so the real repo's .env is never touched.
  rc="$tmp/repo-dotenv"; mkdir -p "$rc"; cp -R "$repo/scripts" "$rc/"; git -C "$rc" init -q
  printf '# fixture\nORCA_IMAGE=my-fleet:latest\n' >"$rc/.env"
  cfd() {
    env -u ORCA_IMAGE "$@" FLEET_DIR="$fc" FLEET_SECRETS_DIR="$sc" FLEET_UID="$(id -u)" APPARMOR_ENABLED_FILE="$tmp/aa-off" \
      COMPOSE_PROJECT_NAME=orca-gen-image-check "$rc/scripts/check-fleet.sh" >"$tmp/cfd.out" 2>&1
  }
  chk "check_fleet_default_image_from_dotenv: passes" 'cfd || { cat "$tmp/cfd.out" >&2; false; }'
  "$rc/scripts/gen-compose.sh" --fleet "$fc" --out "$tmp/dotenv.yaml" 2>/dev/null
  inblk orca-beta-2 's#^    <<: \*orca$#&\n    image: orca-fleet/golden:latest#' <"$tmp/dotenv.yaml" >"$tmp/dotenv-mut.yaml"
  chk "check_fleet_default_image_from_dotenv: golden on a no-file instance fails" '! cfd COMPOSE_FILE="$tmp/dotenv-mut.yaml" && grep -qF "orca-beta-2 image orca-fleet/golden:latest is not the default image (my-fleet:latest)" "$tmp/cfd.out"'
else
  echo "SKIP: check_fleet_* (docker compose or jq not installed)"
fi

[ $fail = 0 ] && echo "check-gen-image: OK"; exit $fail
