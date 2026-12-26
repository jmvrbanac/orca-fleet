#!/usr/bin/env bash
# Usage: [FLEET_DIR=<dir>] [FLEET_SECRETS_DIR=<dir>] scripts/check-fleet.sh
# Static checks of the compose file generated from the fleet dir (FLEET_DIR, else ./fleet, else ./examples),
# via `docker compose config`, plus repo hygiene and host secrets.
# Never starts containers. Exits 0 when all checks pass.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo" || exit 1
FLEET_SECRETS_DIR="${FLEET_SECRETS_DIR:-${ORCA_FLEET_SECRETS:-/etc/orca-fleet}}"
export ORCA_FLEET_SECRETS="$FLEET_SECRETS_DIR"
# shellcheck source=preflight.sh
. "$repo/scripts/preflight.sh"
. "$repo/scripts/fleet-dir.sh"; resolve_fleet_dir || exit 1
fail=0
bad() { echo "FAIL: $*" >&2; fail=1; }

# 1. Preflight on host secrets
inst=(); for d in "$FLEET"/instances/*/; do [ -d "$d" ] && inst+=("$(basename "$d")"); done
[ "${#inst[@]}" -gt 0 ] || bad "no instances/<name>/ directories under $FLEET"
[ "${#inst[@]}" -gt 0 ] && { fleet_preflight "$FLEET_SECRETS_DIR" "${inst[@]}" || fail=1; }

# 2. The generated compose must validate. --no-env-resolution keeps env_file contents out of the output.
# COMPOSE_FILE may point at a mutated copy (tests); otherwise generate from the fleet dir into a temp file.
if [ -z "${COMPOSE_FILE:-}" ]; then
  gen_tmp="$(mktemp)"; trap 'rm -f "$gen_tmp"' EXIT
  "$repo/scripts/gen-compose.sh" --fleet "$FLEET" --out "$gen_tmp" || { bad "gen-compose.sh failed"; exit 1; }
  export COMPOSE_FILE="$gen_tmp"
fi
# --project-directory keeps relative paths on the repo.
cfg=$(docker compose --project-directory "$repo" config --format json --no-env-resolution 2>&1) || { bad "docker compose config failed: $cfg"; exit 1; }
q() { jq -r "$1" <<<"$cfg"; }
qb() { jq -e "$1" <<<"$cfg" >/dev/null 2>&1; }

# 3. Per-instance structure
orcas=$(q '.services | keys[] | select(startswith("orca-"))')
[ -n "$orcas" ] || bad "no orca-* services"
. "$repo/scripts/image-ref.sh"
# Same resolution as docker compose and ensure-image: $ORCA_IMAGE, else ORCA_IMAGE= in <repo>/.env, else the base.
default_image="$("$repo/scripts/ensure-image.sh" --print-image)" || { bad "ensure-image.sh --print-image failed"; exit 1; }
for s in $orcas; do
  n=${s#orca-}
  [ -d "$FLEET/instances/$n" ] || bad "$s has no instances/$n/ directory in $FLEET"
  [ -f "$FLEET/instances/$n/CLAUDE.md" ] || bad "instances/$n/CLAUDE.md missing"
  # Image: instances/<n>/image when present, else the default image
  got_img=$(q ".services[\"$s\"].image")
  if [ -e "$FLEET/instances/$n/image" ]; then
    if want_img=$(read_image_ref "$FLEET/instances/$n/image" 2>/dev/null); then
      [ "$got_img" = "$want_img" ] || bad "$s image $got_img does not match instances/$n/image ($want_img)"
    else
      bad "instances/$n/image is invalid"
    fi
  else
    [ "$got_img" = "$default_image" ] || bad "$s image $got_img is not the default image ($default_image)"
  fi
  qb ".services[\"ts-$n\"]" || bad "sidecar ts-$n missing"
  [ "$(q ".services[\"$s\"].network_mode")" = "service:ts-$n" ] || bad "$s network_mode is not service:ts-$n"
  [ "$(q ".services[\"$s\"].depends_on[\"ts-$n\"].condition")" = service_healthy ] || bad "$s must depend_on ts-$n with condition service_healthy"
  # Sidecar-down guarantee: no alternative network path may exist
  qb ".services[\"$s\"] | has(\"ports\") or has(\"networks\")" && bad "$s has ports:/networks: (would bypass sidecar)"
  qb ".services[\"ts-$n\"] | has(\"ports\")" && bad "ts-$n publishes ports"
  # Network isolation: one private bridge per instance; sidecar on only its own; orca has no networks/ports/own netns
  [ "$(q ".services[\"ts-$n\"].networks | keys | join(\",\")")" = "$n" ] || bad "ts-$n must be attached to exactly one network named $n"
  qb ".networks[\"$n\"]" || bad "top-level network $n missing"
  qb ".services[\"$s\"] | has(\"network_mode\") and (.network_mode | startswith(\"service:\"))" || bad "$s network_mode is not a service: mode"
  # Healthcheck: containerboot health endpoint (the CLI's default socket is not containerboot's TS_SOCKET)
  [ "$(q ".services[\"ts-$n\"].environment.TS_ENABLE_HEALTH_CHECK")" = true ] || bad "ts-$n must set TS_ENABLE_HEALTH_CHECK=true"
  addr=$(q ".services[\"ts-$n\"].environment.TS_LOCAL_ADDR_PORT")
  [ -n "$addr" ] && [ "$addr" != null ] || bad "ts-$n must set TS_LOCAL_ADDR_PORT"
  qb ".services[\"ts-$n\"].healthcheck.test | tostring | (contains(\"/healthz\") and contains(\"$addr\"))" || bad "ts-$n healthcheck does not probe /healthz on TS_LOCAL_ADDR_PORT ($addr)"
  # Mount/env_file sources must belong to this instance
  badsrc=$(q "[.services[\"$s\"].volumes[] | select(.type==\"bind\") | .source | select(contains(\"/$n/\") | not)] | join(\" \")")
  [ -z "$badsrc" ] || bad "$s bind source(s) outside /$n/: $badsrc"
  badenv=$(q "[.services[\"$s\"].env_file[]?.path | select(contains(\"/$n/\") | not)] | join(\" \")")
  [ -z "$badenv" ] || bad "$s env_file outside /$n/: $badenv"
  qb ".services[\"$s\"].env_file | length == 1 and (.[0].path | endswith(\"/$n/tokens.env\"))" || bad "$s env_file must be exactly <secrets>/$n/tokens.env"
  qb ".services[\"ts-$n\"].env_file | length == 2 and (.[0].path | endswith(\"/$n/ts.env\")) and (.[1].path | endswith(\"instances/$n/tailscale.env\"))" || bad "ts-$n env_file must be [<secrets>/$n/ts.env, instances/$n/tailscale.env]"
  qb ".services[\"ts-$n\"].environment | has(\"TS_EXTRA_ARGS\") | not" || bad "ts-$n sets TS_EXTRA_ARGS in compose.yaml (tag must live in instances/$n/tailscale.env)"
  [ "$(q ".services[\"ts-$n\"].environment.TS_USERSPACE")" = false ] || bad "ts-$n must set TS_USERSPACE=false (kernel mode)"
  [ "$(q ".services[\"ts-$n\"].environment.TS_DEBUG_FIREWALL_MODE")" = nftables ] || bad "ts-$n must set TS_DEBUG_FIREWALL_MODE=nftables (hosts without the iptable_filter module)"
  qb ".services[\"$s\"].environment.ORCA_PAIRING_ADDRESS | length > 0" || bad "$s has no per-instance ORCA_PAIRING_ADDRESS"
  # Own volumes
  for v in "$n-worktrees" "$n-claude"; do
    qb ".services[\"$s\"].volumes | map(select(.source==\"$v\")) | length==1" || bad "$s does not mount own volume $v"
  done
  # Secrets mounts :ro  (every bind mount from the secrets root or instances/)
  qb ".services[\"$s\"].volumes | map(select(.type==\"bind\")) | all(.read_only==true)" || bad "$s has a bind mount that is not read-only"
  qb ".services[\"$s\"].volumes | map(select(.target==\"/home/orca/.ssh\" and .read_only==true)) | length==1" || bad "$s .ssh not mounted :ro"
  qb ".services[\"$s\"].volumes | map(select(.target==\"/home/orca/.claude/CLAUDE.md\" and .read_only==true)) | length==1" || bad "$s CLAUDE.md not mounted :ro"
  # Optional instances/<n>/bashrc_extra: mounted iff the file exists, exactly once, :ro, from this instance's own file
  bx='(.volumes // []) | map(select(.target=="/etc/orca/bashrc_extra"))'
  nb=$(q ".services[\"$s\"] | $bx | length")
  if [ "$nb" != 0 ] && ! qb ".services[\"$s\"] | $bx | all(.read_only==true)"; then bad "$s /etc/orca/bashrc_extra not mounted :ro"; fi
  if [ -f "$FLEET/instances/$n/bashrc_extra" ]; then wantb=1; else wantb=0; fi
  if [ "$nb" != "$wantb" ] || { [ "$nb" = 1 ] && ! qb ".services[\"$s\"] | $bx | all(.source | endswith(\"/instances/$n/bashrc_extra\"))"; }; then
    bad "$s /etc/orca/bashrc_extra must be mounted exactly once from instances/$n/bashrc_extra (and only when that file exists)"
  fi
  # Optional <secrets>/<n>/secrets: mounted iff the directory exists, exactly once, :ro, from this instance's own one.
  # compose makes a relative source absolute (against the repo) but does not always clean it, so clean both sides.
  src="$FLEET_SECRETS_DIR/$n/secrets"
  if [ -d "$src" ]; then wants=1; else wants=0; fi
  case "$src" in /*) ;; *) src="$repo/$src" ;; esac
  sx='(.volumes // []) | map(select(.target=="/home/orca/.secrets"))'
  ns=$(q ".services[\"$s\"] | $sx | length")
  if [ "$ns" != "$wants" ] || { [ "$ns" = 1 ] && { ! qb ".services[\"$s\"] | $sx | all(.type==\"bind\" and .read_only==true)" \
      || [ "$(realpath -ms -- "$(q ".services[\"$s\"] | $sx | .[0].source")")" != "$(realpath -ms -- "$src")" ]; }; }; then
    bad "$s /home/orca/.secrets must be mounted read-only exactly once from $n/secrets (and only when that directory exists)"
  fi
done
# bashrc_extra and .secrets belong on orca-* services only (sidecars included in the check)
for s in $(q '.services | keys[] | select(startswith("orca-") | not)'); do
  qb ".services[\"$s\"] | (.volumes // []) | map(select(.target==\"/etc/orca/bashrc_extra\")) | length==0" || bad "$s mounts /etc/orca/bashrc_extra but is not an orca-* service"
  qb ".services[\"$s\"] | (.volumes // []) | map(select(.target==\"/home/orca/.secrets\")) | length==0" || bad "$s mounts /home/orca/.secrets but is not an orca-* service"
done
# Instances must not share volumes
dup=$(q '[.services | to_entries[] | select(.key|startswith("orca-")) | .value.volumes[] | select(.type=="volume") | .source] | group_by(.) | map(select(length>1)) | length')
[ "$dup" = 0 ] || bad "a named volume is shared between orca services"
# No two sidecars share a network
shared=$(q '[.services | to_entries[] | select(.key|startswith("ts-")) | .value.networks | keys[]] | group_by(.) | map(select(length>1)) | length')
[ "$shared" = 0 ] || bad "two ts-* sidecars share a network (breaks the Docker-path wall)"
# Opt-in Docker sidecar (instances/<n>/docker.env), asserted on the resolved config so anchor merges count.
dhost=tcp://127.0.0.1:2375
dsock=unix:///run/user/1000/docker.sock
rkflags="-p 127.0.0.1:2375:2375/tcp"
netopt="bridge=com.docker.network.bridge.host_binding_ipv4=127.0.0.1"
for n in "${inst[@]}"; do
  s="orca-$n"; d="dind-$n"
  if [ ! -f "$FLEET/instances/$n/docker.env" ]; then
    qb ".services[\"$s\"].environment | has(\"DOCKER_HOST\")" && bad "$s sets DOCKER_HOST but instances/$n has no docker.env"
    qb ".volumes[\"$n-docker\"]" && bad "volume $n-docker exists but instances/$n has no docker.env"
    continue
  fi
  qb ".services[\"$d\"]" || { bad "$d missing (instances/$n has docker.env)"; continue; }
  [ "$(q ".services[\"$d\"].network_mode")" = "service:ts-$n" ] || bad "$d network_mode is not service:ts-$n"
  qb ".services[\"$d\"] | has(\"ports\")" && bad "$d has ports: (would bypass sidecar)"
  qb ".services[\"$d\"] | has(\"networks\")" && bad "$d has networks: (would bypass sidecar)"
  [ "$(q ".services[\"$d\"].depends_on[\"ts-$n\"].condition")" = service_healthy ] || bad "$d must depend_on ts-$n with condition service_healthy"
  [ "$(q ".services[\"$s\"].depends_on[\"$d\"].condition")" = service_healthy ] || bad "$s must depend_on $d with condition service_healthy"
  qb ".services[\"$d\"].security_opt | map(select(startswith(\"apparmor=\"))) == [\"apparmor=orca-fleet-dind\"]" \
    || bad "$d must set exactly one security_opt apparmor= entry: apparmor=orca-fleet-dind"
  qb ".services[\"$d\"].entrypoint != null" && bad "$d must not override entrypoint (the image's entrypoint runs rootlesskit)"
  qb ".services[\"$d\"].volumes | map(select(.type==\"volume\" and .source==\"$n-docker\")) | length==1" || bad "$d does not mount own volume $n-docker"
  # Loopback only: the image's entrypoint adds an all-interfaces :2375 listener unless the command starts with dockerd.
  [ "$(q ".services[\"$d\"].command[0]")" = dockerd ] || bad "$d command must start with dockerd"
  # TCP for orca-<n>; the unix socket stays inside dind-<n> (Testcontainers' Ryuk mounts it there).
  [ "$(q "[.services[\"$d\"].command as \$c | range(\$c|length) | select(\$c[.]==\"-H\" or \$c[.]==\"--host\") | \$c[.+1]] | join(\" \")")" = "$dhost $dsock" ] \
    || bad "$d dockerd -H must be exactly $dhost $dsock"
  # Rootless dockerd listens in rootlesskit's own netns; this forward is what puts :2375 on the shared netns's loopback.
  [ "$(q ".services[\"$d\"].environment.DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS")" = "$rkflags" ] \
    || bad "$d must set DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS=$rkflags (exactly)"
  [ "$(q "[.services[\"$d\"].command as \$c | range(\$c|length) | select(\$c[.]==\"--ip\") | \$c[.+1]] | join(\" \")")" = 127.0.0.1 ] \
    || bad "$d dockerd must set --ip 127.0.0.1"
  qb ".services[\"$d\"].command | map(select(startswith(\"-H=\") or startswith(\"--host=\") or startswith(\"--ip=\") or startswith(\"--default-network-opt=\") or contains(\"0.0.0.0\"))) | length==0" \
    || bad "$d dockerd has a --host=/--ip=/--default-network-opt= form or 0.0.0.0 (use the separate-argument forms)"
  # --ip only covers the default bridge; this sets the bind address for user-defined and compose networks.
  [ "$(q "[.services[\"$d\"].command as \$c | range(\$c|length) | select(\$c[.]==\"--default-network-opt\") | \$c[.+1]] | join(\" \")")" = "$netopt" ] \
    || bad "$d dockerd must set --default-network-opt $netopt (exactly once)"
  [ "$(q ".services[\"$s\"].environment.DOCKER_HOST")" = "$dhost" ] || bad "$s must set DOCKER_HOST=$dhost"
  # Resource ceiling: 0 or unset means unlimited
  qb ".services[\"$d\"].mem_limit | (. != null and (tostring | tonumber) > 0)" || bad "$d must set a non-zero mem_limit"
  qb ".services[\"$d\"].cpus | (. != null and (tostring | tonumber) > 0)" || bad "$d must set non-zero cpus"
  # The docker volume is this sidecar's alone
  others=$(q "[.services | to_entries[] | select(.key != \"$d\") | select([.value.volumes[]? | .source] | index(\"$n-docker\") != null) | .key] | join(\" \")")
  [ -z "$others" ] || bad "volume $n-docker is mounted by a service other than $d: $others"
done
# Every dind-* belongs to an instance that opted in
for d in $(q '.services | keys[] | select(startswith("dind-"))'); do
  [ -f "$FLEET/instances/${d#dind-}/docker.env" ] || bad "$d exists but instances/${d#dind-} has no docker.env"
done
# Every service: no host Docker socket, privileged only on dind-*, every orca-* drops all capabilities
for k in $(q '.services | keys[]'); do
  qb ".services[\"$k\"].volumes[]? | select(.type==\"bind\") | .source | select(contains(\"docker.sock\"))" && bad "$k bind-mounts docker.sock"
  case "$k" in dind-*) ;; *) qb ".services[\"$k\"].privileged == true" && bad "$k is privileged (only dind-* may be)" ;; esac
  case "$k" in orca-*)
    qb ".services[\"$k\"].cap_drop | index(\"ALL\") != null" || bad "$k must cap_drop ALL"
    qb ".services[\"$k\"].security_opt | index(\"no-new-privileges:true\") != null" || bad "$k must set security_opt no-new-privileges:true"
    [ "$(q ".services[\"$k\"].user")" = "1000:1000" ] || bad "$k must run as user 1000:1000" ;;
  esac
done
# Tier tags: read from the instance's non-secret tailscale.env, found via the compose config
for n in "${inst[@]}"; do
  f=$(q ".services[\"ts-$n\"].env_file[]?.path | select(endswith(\"instances/$n/tailscale.env\"))")
  if [ -f "$f" ]; then
    grep -qE -- '^TS_EXTRA_ARGS=--advertise-tags=tag:orca-[A-Za-z0-9-]+$' "$f" || bad "ts-$n: $f needs TS_EXTRA_ARGS=--advertise-tags=tag:orca-<tier>"
    case "$n" in   # reference instance names keep their reference tiers
      personal-main) want=tag:orca-personal ;; work-dev-1) want=tag:orca-work-dev ;; work-prod-1) want=tag:orca-work-prod ;; *) want= ;;
    esac
    [ -z "$want" ] || grep -qx -- "TS_EXTRA_ARGS=--advertise-tags=$want" "$f" || bad "ts-$n: $f lacks TS_EXTRA_ARGS=--advertise-tags=$want"
  else bad "ts-$n instance tag file instances/$n/tailscale.env missing"; fi
done

# 4. No secrets tracked or present under the fleet's instances/
secret_re='(\.(env|key|pem)$|(^|/)id_[^/]*$|(^|/)known_hosts$|(^|/)compose\.override\.ya?ml$|(^|/)docker-compose\.override\.ya?ml$)'
if git ls-files | grep -vE '^examples/instances/[^/]+/(tailscale|docker)\.env$' | grep -E "$secret_re" >/dev/null; then bad "secret-like file tracked by git"; fi
if git ls-files fleet compose.yaml | grep . >/dev/null; then bad "fleet/ or generated compose.yaml is tracked by git (they are git-ignored on purpose)"; fi
if find "$FLEET/instances" -type f ! -name CLAUDE.md ! -name README.md ! -name tailscale.env ! -name docker.env ! -name docker.env.example ! -name bashrc_extra ! -name image | grep . >/dev/null; then bad "unexpected files under instances/ (secrets belong in $FLEET_SECRETS_DIR)"; fi
# instances/<n>/docker.env is non-secret: only the sidecar limits (and comments) allowed
for f in "$FLEET"/instances/*/docker.env; do
  [ -f "$f" ] || continue
  if grep -vE '^([[:space:]]*(#.*)?|DIND_(MEM_LIMIT|CPUS)=[0-9.kmg]*)$' "$f" | grep . >/dev/null; then bad "$f may only hold DIND_MEM_LIMIT= and DIND_CPUS= (no secrets)"; fi
done
# instances/<n>/tailscale.env is non-secret: only TS_EXTRA_ARGS (and comments) allowed
for f in "$FLEET"/instances/*/tailscale.env; do
  [ -f "$f" ] || continue
  if grep -vE '^(#.*|TS_EXTRA_ARGS=--advertise-tags=tag:[A-Za-z0-9-]+|)$' "$f" | grep . >/dev/null; then bad "$f may only hold TS_EXTRA_ARGS=--advertise-tags=... (no secrets)"; fi
done

[ "$fail" = 0 ] && echo "OK: fleet checks passed"
exit "$fail"
