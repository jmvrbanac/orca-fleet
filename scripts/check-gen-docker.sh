#!/usr/bin/env bash
# Offline test of the opt-in Docker sidecar in scripts/gen-compose.sh: fixture fleets in a temp dir,
# instances/<name>/docker.env turns on dind-<name>, strict docker.env parsing, prod warning, and
# byte-identical output for a fleet without docker.env (against scripts/testdata/gen-compose-no-docker.golden.yaml,
# produced by the generator before Docker support). Validates the YAML with `docker compose config`
# when docker is installed (never starts anything).
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
gen="$repo/scripts/gen-compose.sh"
golden="$repo/scripts/testdata/gen-compose-no-docker.golden.yaml"
tmp="$(mktemp -d)" || exit 1; trap 'rm -rf "$tmp"' EXIT
fail=0; chk() { if ! eval "$2"; then echo "FAIL: $1" >&2; fail=1; fi; }

# mkfleet <dir> <name>:<tag>...  -> a fleet with CLAUDE.md + tailscale.env per instance, no docker.env
mkfleet() {
  local dir="$1" spec n t; shift
  for spec in "$@"; do
    n="${spec%%:*}"; t="${spec#*:}"
    mkdir -p "$dir/instances/$n"
    echo "# $n" >"$dir/instances/$n/CLAUDE.md"
    printf '# Non-secret.\nTS_EXTRA_ARGS=--advertise-tags=%s\n' "$t" >"$dir/instances/$n/tailscale.env"
  done
}
# run_gen <fleet> -> writes $tmp/out.yaml and $tmp/err, returns the generator's status
run_gen() { rm -f "$tmp/out.yaml"; "$gen" --fleet "$1" --out "$tmp/out.yaml" 2>"$tmp/err"; }
# svc <name> -> the block of service <name> from $tmp/out.yaml (up to the next blank line)
svc() { sed -n "/^  $1:\$/,/^\$/p" "$tmp/out.yaml"; }
fleet_std=(alpha:tag:orca-personal beta-2:tag:orca-work-dev gamma:tag:orca-work-prod)

# no_docker_env_is_byte_identical
f="$tmp/f0"; mkfleet "$f" "${fleet_std[@]}"
run_gen "$f"
chk "no_docker_env_is_byte_identical" 'sed "s#$f#@FLEET@#g" "$tmp/out.yaml" | cmp -s - "$golden"'
chk "no_docker_env_is_byte_identical: no dind/DOCKER_HOST/-docker" '! grep -qE "dind|DOCKER_HOST|-docker:" "$tmp/out.yaml"'

# empty_docker_env_gets_defaults
f="$tmp/f1"; mkfleet "$f" alpha:tag:orca-personal; : >"$f/instances/alpha/docker.env"
chk "empty_docker_env_gets_defaults: generates" 'run_gen "$f"'
chk "empty_docker_env_gets_defaults: dind-alpha with defaults" 'svc dind-alpha | grep -qx "    mem_limit: 4g" && svc dind-alpha | grep -qx "    cpus: \"2\""'
chk "empty_docker_env_gets_defaults: sidecar wiring" 'svc dind-alpha | grep -qx "    <<: \*dind" && svc dind-alpha | grep -qx "    network_mode: service:ts-alpha" && svc dind-alpha | grep -qx "      ts-alpha:" && svc dind-alpha | grep -qx "      - alpha-docker:/home/rootless/.local/share/docker"'
chk "empty_docker_env_gets_defaults: no ports/networks/docker.sock on dind" '! svc dind-alpha | grep -qE "^    (ports|networks):|docker\.sock"'
chk "empty_docker_env_gets_defaults: orca-alpha gets DOCKER_HOST and depends on dind" 'svc orca-alpha | grep -qx "      DOCKER_HOST: tcp://127.0.0.1:2375" && svc orca-alpha | grep -qx "      dind-alpha:" && svc orca-alpha | grep -qx "      ts-alpha:"'
chk "empty_docker_env_gets_defaults: volume alpha-docker" 'grep -qx "  alpha-docker:" "$tmp/out.yaml"'
chk "empty_docker_env_gets_defaults: x-dind anchor present and pinned" 'grep -qx "x-dind: &dind" "$tmp/out.yaml" && grep -qE "^  image: docker:[0-9]+-dind-rootless@sha256:[0-9a-f]{64}" "$tmp/out.yaml" && grep -q "apparmor=orca-fleet-dind" "$tmp/out.yaml"'
chk "empty_docker_env_gets_defaults: dockerd on loopback only" 'grep -qF "command: [\"dockerd\", \"-H\", \"tcp://127.0.0.1:2375\", \"--ip\", \"127.0.0.1\"]" "$tmp/out.yaml" && ! grep -q "0\.0\.0\.0" "$tmp/out.yaml"'
chk "empty_docker_env_gets_defaults: only dind is privileged" '[ "$(grep -c "privileged: true" "$tmp/out.yaml")" = 1 ] && sed -n "/^x-dind:/,/^\$/p" "$tmp/out.yaml" | grep -q "privileged: true"'
chk "empty_docker_env_gets_defaults: no warning for non-prod" '[ ! -s "$tmp/err" ]'

# override_mem_limit
f="$tmp/f2"; mkfleet "$f" alpha:tag:orca-personal
printf '# sidecar limits\n\nDIND_MEM_LIMIT=8g\nDIND_CPUS=1.5\n' >"$f/instances/alpha/docker.env"
chk "override_mem_limit: generates" 'run_gen "$f"'
chk "override_mem_limit: 8g and 1.5" 'svc dind-alpha | grep -qx "    mem_limit: 8g" && svc dind-alpha | grep -qx "    cpus: \"1.5\""'
printf 'DIND_MEM_LIMIT=512m' >"$f/instances/alpha/docker.env"   # no trailing newline
chk "override_mem_limit: last line without newline is read" 'run_gen "$f" && svc dind-alpha | grep -qx "    mem_limit: 512m"'

# unknown_key_rejected
f="$tmp/f3"; mkfleet "$f" alpha:tag:orca-personal; echo "DOCKER_HOST=tcp://0.0.0.0:2375" >"$f/instances/alpha/docker.env"
chk "unknown_key_rejected: fails" '! run_gen "$f"'
chk "unknown_key_rejected: names file and key" 'grep -q "instances/alpha/docker.env" "$tmp/err" && grep -q "DOCKER_HOST" "$tmp/err"'
chk "unknown_key_rejected: out not written" '[ ! -e "$tmp/out.yaml" ]'
echo "export DIND_CPUS=2" >"$f/instances/alpha/docker.env"
chk "unknown_key_rejected: non KEY=value line fails" '! run_gen "$f" && grep -q "instances/alpha/docker.env" "$tmp/err"'
echo "DIND_MEM_LIMIT=\$(touch $tmp/pwned)" >"$f/instances/alpha/docker.env"
chk "unknown_key_rejected: no shell evaluation" '! run_gen "$f" && [ ! -e "$tmp/pwned" ] && grep -q "DIND_MEM_LIMIT" "$tmp/err"'

# bad_cpus_rejected
f="$tmp/f4"; mkfleet "$f" alpha:tag:orca-personal; echo "DIND_CPUS=two" >"$f/instances/alpha/docker.env"
chk "bad_cpus_rejected: fails naming file and key" '! run_gen "$f" && grep -q "instances/alpha/docker.env" "$tmp/err" && grep -q "DIND_CPUS" "$tmp/err"'
echo 'DIND_CPUS="2"' >"$f/instances/alpha/docker.env"
chk "bad_cpus_rejected: quoted value fails" '! run_gen "$f"'
echo "DIND_MEM_LIMIT=4GB" >"$f/instances/alpha/docker.env"
chk "bad_cpus_rejected: bad mem size fails naming key" '! run_gen "$f" && grep -q "DIND_MEM_LIMIT" "$tmp/err"'

# zero_limits_rejected: 0 means "unlimited" to Docker, which breaks the resource ceiling; a size needs a unit
for v in DIND_MEM_LIMIT=0 DIND_MEM_LIMIT=0m DIND_MEM_LIMIT=0g DIND_MEM_LIMIT=000k DIND_MEM_LIMIT=4 DIND_CPUS=0 DIND_CPUS=0.0 DIND_CPUS=00.000; do
  echo "$v" >"$f/instances/alpha/docker.env"
  chk "zero_limits_rejected: $v fails naming file and key" '! run_gen "$f" && grep -q "instances/alpha/docker.env" "$tmp/err" && grep -q "${v%%=*}" "$tmp/err" && [ ! -e "$tmp/out.yaml" ]'
done
for v in DIND_MEM_LIMIT=10g DIND_MEM_LIMIT=100m DIND_CPUS=0.5 DIND_CPUS=10; do
  echo "$v" >"$f/instances/alpha/docker.env"
  chk "zero_limits_rejected: $v still accepted" 'run_gen "$f"'
done

# mixed_fleet_only_enabled_instance_has_dind
f="$tmp/f5"; mkfleet "$f" "${fleet_std[@]}"; : >"$f/instances/beta-2/docker.env"
chk "mixed_fleet_only_enabled_instance_has_dind: generates" 'run_gen "$f"'
chk "mixed_fleet_only_enabled_instance_has_dind: one dind service" '[ "$(grep -cE "^  dind-" "$tmp/out.yaml")" = 1 ] && grep -qx "  dind-beta-2:" "$tmp/out.yaml"'
chk "mixed_fleet_only_enabled_instance_has_dind: one DOCKER_HOST" '[ "$(grep -c "DOCKER_HOST" "$tmp/out.yaml")" = 1 ] && svc orca-beta-2 | grep -q DOCKER_HOST'
chk "mixed_fleet_only_enabled_instance_has_dind: one -docker volume" '[ "$(grep -cE "^  [a-z0-9-]+-docker:" "$tmp/out.yaml")" = 1 ] && grep -qx "  beta-2-docker:" "$tmp/out.yaml"'
chk "mixed_fleet_only_enabled_instance_has_dind: others untouched" '! svc orca-alpha | grep -q dind && ! svc orca-gamma | grep -q dind'

# hyphenated_name
f="$tmp/f6"; mkfleet "$f" my-dev-box:tag:orca-work-dev; : >"$f/instances/my-dev-box/docker.env"
chk "hyphenated_name: generates" 'run_gen "$f"'
chk "hyphenated_name: names intact" 'grep -qx "  dind-my-dev-box:" "$tmp/out.yaml" && svc dind-my-dev-box | grep -qx "    network_mode: service:ts-my-dev-box" && svc orca-my-dev-box | grep -qx "      dind-my-dev-box:" && grep -qx "  my-dev-box-docker:" "$tmp/out.yaml"'

# prod_tag_warns_but_succeeds
f="$tmp/f7"; mkfleet "$f" "${fleet_std[@]}"; : >"$f/instances/gamma/docker.env"
chk "prod_tag_warns_but_succeeds: exit 0" 'run_gen "$f"'
chk "prod_tag_warns_but_succeeds: stderr names prod and instance" 'grep -q prod "$tmp/err" && grep -q gamma "$tmp/err"'
chk "prod_tag_warns_but_succeeds: dind-gamma generated" 'grep -qx "  dind-gamma:" "$tmp/out.yaml"'
: >"$f/instances/beta-2/docker.env"; rm "$f/instances/gamma/docker.env"
chk "prod_tag_warns_but_succeeds: no warning without prod" 'run_gen "$f" && [ ! -s "$tmp/err" ]'
# prod in a later tag of the --advertise-tags list also warns
f="$tmp/f7b"; mkfleet "$f" delta:tag:a,tag:a-prod; : >"$f/instances/delta/docker.env"
chk "prod_tag_warns_but_succeeds: prod in a later tag warns" 'run_gen "$f" && grep -q prod "$tmp/err" && grep -q delta "$tmp/err"'

# compose_config_valid (docker compose config only; never starts anything; throwaway project name)
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  f="$tmp/f8"; mkfleet "$f" "${fleet_std[@]}"; : >"$f/instances/beta-2/docker.env"; echo "DIND_MEM_LIMIT=8g" >"$f/instances/gamma/docker.env"
  sec="$tmp/secrets"; for n in alpha beta-2 gamma; do mkdir -p "$sec/$n/ssh"; : >"$sec/$n/ts.env"; : >"$sec/$n/tokens.env"; done
  run_gen "$f"
  chk "compose_config_valid" 'ORCA_FLEET_SECRETS="$sec" COMPOSE_FILE="$tmp/out.yaml" docker compose -p orca-gen-docker-check --project-directory "$repo" config --no-env-resolution >"$tmp/cfg" 2>&1 || { cat "$tmp/cfg" >&2; false; }'
else
  echo "SKIP: compose_config_valid (docker compose not installed)"
fi

[ $fail = 0 ] && echo "check-gen-docker: OK"; exit $fail
