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
export FLEET_SECRETS_DIR="$tmp/nosecrets"   # never read the host's /etc/orca-fleet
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
chk "empty_docker_env_gets_defaults: dockerd on loopback only" 'grep -qxF "  command: [\"dockerd\", \"-H\", \"tcp://127.0.0.1:2375\", \"-H\", \"unix:///run/user/1000/docker.sock\", \"--ip\", \"127.0.0.1\", \"--default-network-opt\", \"bridge=com.docker.network.bridge.host_binding_ipv4=127.0.0.1\"]" "$tmp/out.yaml"'
chk "empty_docker_env_gets_defaults: loopback-only rootlesskit forward" '[ "$(grep -c "DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS" "$tmp/out.yaml")" = 1 ] && sed -n "/^x-dind:/,/^\$/p" "$tmp/out.yaml" | grep -qxF "    DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS: \"-p 127.0.0.1:2375:2375/tcp\""'
chk "empty_docker_env_gets_defaults: no 0.0.0.0 anywhere" '! grep -q "0\.0\.0\.0" "$tmp/out.yaml"'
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

# check_fleet_*: scripts/check-fleet.sh on a Docker fleet (alpha + beta-2 with docker.env, gamma without).
# Mutation tests copy the generated compose, break one property and expect check-fleet to FAIL with
# that property's message (COMPOSE_FILE points check-fleet at the copy). `docker compose config` only,
# under a throwaway project name; AppArmor preflight is turned off via a fixture file.
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
  fc="$tmp/fc"; mkfleet "$fc" "${fleet_std[@]}"; : >"$fc/instances/alpha/docker.env"; echo "DIND_MEM_LIMIT=8g" >"$fc/instances/beta-2/docker.env"
  sc="$tmp/sc"; for n in alpha beta-2 gamma; do
    mkdir -p "$sc/$n/ssh"; chmod 700 "$sc/$n/ssh"; echo "TS_AUTHKEY=tskey-fake" >"$sc/$n/ts.env"; echo "X=fake" >"$sc/$n/tokens.env"
    echo fake >"$sc/$n/ssh/id_fake"; chmod 600 "$sc/$n/ts.env" "$sc/$n/tokens.env" "$sc/$n/ssh/id_fake"; done
  echo N >"$tmp/aa-off"
  # cf [compose-file] -> runs check-fleet on $fc; output in $tmp/cf.out
  cf() {
    if [ $# -gt 0 ]; then set -- env COMPOSE_FILE="$1"; else set -- env; fi
    "$@" FLEET_DIR="$fc" FLEET_SECRETS_DIR="$sc" FLEET_UID="$(id -u)" APPARMOR_ENABLED_FILE="$tmp/aa-off" \
      COMPOSE_PROJECT_NAME=orca-gen-docker-check "$repo/scripts/check-fleet.sh" >"$tmp/cf.out" 2>&1
  }
  chk "check_fleet_docker_fleet_passes" 'cf || { cat "$tmp/cf.out" >&2; false; }'
  base="$tmp/base.yaml"; "$gen" --fleet "$fc" --out "$base" 2>/dev/null
  # An inactive docker.env.example (as shipped in examples/) is allowed and keeps Docker off for that instance.
  : >"$fc/instances/gamma/docker.env.example"
  chk "check_fleet_docker_env_example_allowed" 'cf || { cat "$tmp/cf.out" >&2; false; }'
  chk "check_fleet_docker_env_example_inactive" '! "$gen" --fleet "$fc" --out "$tmp/ex.yaml" 2>/dev/null || ! grep -q "^  dind-gamma:" "$tmp/ex.yaml"'
  rm -f "$fc/instances/gamma/docker.env.example"
  chk "check_fleet_docker_fleet_passes: generated copy" 'cf "$base" || { cat "$tmp/cf.out" >&2; false; }'
  # mutate <label> <message> <cmd...>: cmd reads $base on stdin and writes the mutated compose to stdout
  mutate() {
    local label="$1" msg="$2"; shift 2
    "$@" <"$base" >"$tmp/mut.yaml"
    if cmp -s "$base" "$tmp/mut.yaml"; then echo "FAIL: check_fleet_mutation $label: mutation changed nothing" >&2; fail=1; return; fi
    if cf "$tmp/mut.yaml"; then echo "FAIL: check_fleet_mutation $label: check-fleet passed" >&2; fail=1
    elif ! grep -qF -- "$msg" "$tmp/cf.out"; then echo "FAIL: check_fleet_mutation $label: no '$msg' in:" >&2; sed 's/^/    /' "$tmp/cf.out" >&2; fail=1; fi
  }
  # in <svc> <sed-cmd>: apply sed-cmd only inside service <svc>'s block
  inblk() { sed "/^  $1:\$/,/^\$/{$2}"; }
  # ins <svc> <line>: insert line right after service <svc>'s header
  ins() { awk -v h="  $1:" -v l="$2" '{print} $0==h{print l}'; }
  # before <regex> <text>: insert text (may contain \n) before the first line matching regex
  before() { awk -v r="$1" -v t="$2" '$0~r && !d{print t; d=1} {print}'; }

  mutate dind_netns "dind-beta-2 network_mode is not service:ts-beta-2" inblk dind-beta-2 's/service:ts-beta-2/service:ts-alpha/'
  mutate dind_ports "dind-beta-2 has ports:" ins dind-beta-2 '    ports: ["2375:2375"]'
  mutate dind_networks "dind-beta-2 has networks:" inblk dind-beta-2 's/^    network_mode: service:ts-beta-2$/    networks: [beta-2]/'
  mutate dind_depends_ts "dind-beta-2 must depend_on ts-beta-2 with condition service_healthy" inblk dind-beta-2 's/service_healthy/service_started/'
  mutate orca_depends_dind "orca-beta-2 must depend_on dind-beta-2 with condition service_healthy" inblk orca-beta-2 '/^      dind-beta-2:$/{n;s/service_healthy/service_started/}'
  mutate dind_apparmor "dind-beta-2 must set exactly one security_opt apparmor= entry: apparmor=orca-fleet-dind" ins dind-beta-2 '    security_opt: ["apparmor=unconfined"]'
  mutate dind_apparmor_extra "dind-beta-2 must set exactly one security_opt apparmor= entry: apparmor=orca-fleet-dind" ins dind-beta-2 '    security_opt: ["apparmor=orca-fleet-dind", "apparmor=unconfined"]'
  mutate dind_entrypoint "dind-beta-2 must not override entrypoint" ins dind-beta-2 '    entrypoint: ["dockerd-entrypoint.sh"]'
  mutate dind_own_volume "dind-beta-2 does not mount own volume beta-2-docker" inblk dind-beta-2 's/- beta-2-docker:/- alpha-docker:/'
  mutate docker_volume_shared "volume beta-2-docker is mounted by a service other than dind-beta-2" inblk orca-alpha 's#^      - alpha-worktrees:.*#&\n      - beta-2-docker:/mnt#'
  mutate dockerd_host "dind-alpha dockerd -H must be exactly tcp://127.0.0.1:2375 unix:///run/user/1000/docker.sock" sed 's#"tcp://127.0.0.1:2375", "-H"#"tcp://0.0.0.0:2375", "-H"#'
  mutate dockerd_unix_missing "dind-alpha dockerd -H must be exactly tcp://127.0.0.1:2375 unix:///run/user/1000/docker.sock" sed 's#, "-H", "unix:///run/user/1000/docker.sock"##'
  mutate dockerd_unix_path "dind-alpha dockerd -H must be exactly tcp://127.0.0.1:2375 unix:///run/user/1000/docker.sock" sed 's#unix:///run/user/1000/docker.sock#unix:///var/run/docker.sock#'
  mutate dockerd_extra_host "dind-alpha dockerd -H must be exactly tcp://127.0.0.1:2375 unix:///run/user/1000/docker.sock" sed 's#"--ip", "127.0.0.1", "--default#"--ip", "127.0.0.1", "--host", "tcp://127.0.0.1:2376", "--default#'
  rkmsg="dind-alpha must set DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS=-p 127.0.0.1:2375:2375/tcp (exactly)"
  mutate rootlesskit_missing "$rkmsg" sed 's/^    DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS: .*/    FOO: bar/'
  mutate rootlesskit_all_ifaces "$rkmsg" sed 's#"-p 127.0.0.1:2375:2375/tcp"#"-p 0.0.0.0:2375:2375/tcp"#'
  mutate rootlesskit_extra "$rkmsg" sed 's#"-p 127.0.0.1:2375:2375/tcp"#"-p 127.0.0.1:2375:2375/tcp -p 127.0.0.1:5432:5432/tcp"#'
  mutate rootlesskit_service_override "dind-beta-2 must set DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS=-p 127.0.0.1:2375:2375/tcp (exactly)" ins dind-beta-2 '    environment: {FOO: bar}'
  mutate dockerd_ip "dind-alpha dockerd must set --ip 127.0.0.1" sed 's#"--ip", "127.0.0.1"#"--ip", "0.0.0.0"#'
  mutate dockerd_eq_form "dind-alpha dockerd has a --host=/--ip=/--default-network-opt= form or 0.0.0.0" sed 's#"--ip", "127.0.0.1", "--default#"--ip", "127.0.0.1", "--ip=0.0.0.0", "--default#'
  dnmsg="dind-alpha dockerd must set --default-network-opt bridge=com.docker.network.bridge.host_binding_ipv4=127.0.0.1 (exactly once)"
  mutate dockerd_netopt_missing "$dnmsg" sed 's#, "--default-network-opt", "bridge=com.docker.network.bridge.host_binding_ipv4=127.0.0.1"##'
  mutate dockerd_netopt_all_ifaces "$dnmsg" sed 's#host_binding_ipv4=127.0.0.1"#host_binding_ipv4=0.0.0.0"#'
  mutate dockerd_netopt_extra "$dnmsg" sed '/^  command: \["dockerd"/s#\]$#, "--default-network-opt", "bridge=com.docker.network.bridge.host_binding_ipv4=0.0.0.0"]#'
  mutate dockerd_netopt_eq_form "dind-alpha dockerd has a --host=/--ip=/--default-network-opt= form or 0.0.0.0" sed '/^  command: \["dockerd"/s#\]$#, "--default-network-opt=bridge=com.docker.network.bridge.host_binding_ipv4=127.0.0.2"]#'
  mutate dockerd_first "dind-alpha command must start with dockerd" sed 's#command: \["dockerd", #command: [#'
  mutate docker_host "orca-beta-2 must set DOCKER_HOST=tcp://127.0.0.1:2375" inblk orca-beta-2 '/DOCKER_HOST/d'
  mutate dind_mem_zero "dind-beta-2 must set a non-zero mem_limit" inblk dind-beta-2 's/mem_limit: 8g/mem_limit: 0/'
  mutate dind_cpus_zero "dind-alpha must set non-zero cpus" inblk dind-alpha 's/cpus: "2"/cpus: "0"/'
  mutate docker_sock "ts-gamma bind-mounts docker.sock" inblk ts-gamma 's#^      - gamma-ts:.*#&\n      - /var/run/docker.sock:/var/run/docker.sock#'
  mutate privileged_ts "ts-gamma is privileged (only dind-* may be)" ins ts-gamma '    privileged: true'
  mutate privileged_orca "orca-alpha is privileged (only dind-* may be)" ins orca-alpha '    privileged: true'
  mutate orca_caps "orca-alpha must cap_drop ALL" ins orca-alpha '    cap_drop: []'
  mutate orca_no_new_privs "orca-alpha must set security_opt no-new-privileges:true" ins orca-alpha '    security_opt: []'
  mutate orca_user "orca-alpha must run as user 1000:1000" ins orca-alpha '    user: "0:0"'
  mutate dind_missing "dind-alpha missing (instances/alpha has docker.env)" sh -c "sed '/^  dind-alpha:\$/,/^\$/d' | sed '/^  orca-alpha:\$/,/^\$/{/^      dind-alpha:\$/,+1d}'"
  mutate dind_without_docker_env "dind-gamma exists but instances/gamma has no docker.env" before '^networks:$' $'  dind-gamma:\n    <<: *dind\n    network_mode: service:ts-gamma\n'
  mutate dind_orphan "dind-zeta exists but instances/zeta has no docker.env" before '^networks:$' $'  dind-zeta:\n    <<: *dind\n    network_mode: service:ts-alpha\n'
  mutate docker_host_without_docker_env "orca-gamma sets DOCKER_HOST but instances/gamma has no docker.env" inblk orca-gamma 's#^      ORCA_PORT: .*#&\n      DOCKER_HOST: tcp://127.0.0.1:2375#'
  mutate docker_volume_without_docker_env "volume gamma-docker exists but instances/gamma has no docker.env" sh -c 'sed "/^  orca-gamma:\$/,/^\$/s#^      - gamma-worktrees:.*#&\n      - gamma-docker:/mnt#"; echo "  gamma-docker:"'
  # docker.env is not secret: anything but the sidecar limits fails (generator skipped via COMPOSE_FILE)
  cp "$fc/instances/alpha/docker.env" "$tmp/alpha-docker.env"; echo "AWS_SECRET_ACCESS_KEY=abc" >>"$fc/instances/alpha/docker.env"
  chk "check_fleet_docker_env_secret_rejected" '! cf "$base" && grep -qF "instances/alpha/docker.env may only hold DIND_MEM_LIMIT= and DIND_CPUS=" "$tmp/cf.out"'
  cp "$tmp/alpha-docker.env" "$fc/instances/alpha/docker.env"
  printf '# limits\n\nDIND_MEM_LIMIT=8g\nDIND_CPUS=1.5\n' >"$fc/instances/alpha/docker.env"
  chk "check_fleet_docker_env_comments_and_limits_ok" 'cf "$base" || { cat "$tmp/cf.out" >&2; false; }'
  cp "$tmp/alpha-docker.env" "$fc/instances/alpha/docker.env"
else
  echo "SKIP: check_fleet_* (docker compose or jq not installed)"
fi

[ $fail = 0 ] && echo "check-gen-docker: OK"; exit $fail
