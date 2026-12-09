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
images=$(q '[.services | to_entries[] | select(.key|startswith("orca-")) | .value.image] | unique | length')
[ "$images" = 1 ] || bad "orca-* services do not all use the same image ($images distinct)"
for s in $orcas; do
  n=${s#orca-}
  [ -d "$FLEET/instances/$n" ] || bad "$s has no instances/$n/ directory in $FLEET"
  [ -f "$FLEET/instances/$n/CLAUDE.md" ] || bad "instances/$n/CLAUDE.md missing"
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
done
# Instances must not share volumes
dup=$(q '[.services | to_entries[] | select(.key|startswith("orca-")) | .value.volumes[] | select(.type=="volume") | .source] | group_by(.) | map(select(length>1)) | length')
[ "$dup" = 0 ] || bad "a named volume is shared between orca services"
# No two sidecars share a network
shared=$(q '[.services | to_entries[] | select(.key|startswith("ts-")) | .value.networks | keys[]] | group_by(.) | map(select(length>1)) | length')
[ "$shared" = 0 ] || bad "two ts-* sidecars share a network (breaks the Docker-path wall)"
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
if git ls-files | grep -vE '^examples/instances/[^/]+/tailscale\.env$' | grep -E "$secret_re" >/dev/null; then bad "secret-like file tracked by git"; fi
if git ls-files fleet compose.yaml | grep . >/dev/null; then bad "fleet/ or generated compose.yaml is tracked by git (they are git-ignored on purpose)"; fi
if find "$FLEET/instances" -type f ! -name CLAUDE.md ! -name README.md ! -name tailscale.env | grep . >/dev/null; then bad "unexpected files under instances/ (secrets belong in $FLEET_SECRETS_DIR)"; fi
# instances/<n>/tailscale.env is non-secret: only TS_EXTRA_ARGS (and comments) allowed
for f in "$FLEET"/instances/*/tailscale.env; do
  [ -f "$f" ] || continue
  if grep -vE '^(#.*|TS_EXTRA_ARGS=--advertise-tags=tag:[A-Za-z0-9-]+|)$' "$f" | grep . >/dev/null; then bad "$f may only hold TS_EXTRA_ARGS=--advertise-tags=... (no secrets)"; fi
done

[ "$fail" = 0 ] && echo "OK: fleet checks passed"
exit "$fail"
