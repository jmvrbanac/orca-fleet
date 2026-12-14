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
chk "image_override_exact: other services unchanged" 'for s in orca-beta-2 orca-gamma ts-alpha ts-beta-2 ts-gamma; do [ "$(svc $s | sed "s#$f#@F@#g")" = "$(svc $s "$tmp/nofile.yaml" | sed "s#$tmp/f0#@F@#g")" ] || exit 1; done'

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

[ $fail = 0 ] && echo "check-gen-image: OK"; exit $fail
