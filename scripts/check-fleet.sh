#!/usr/bin/env bash
# Usage: [FLEET_SECRETS_DIR=<dir>] scripts/check-fleet.sh
# Static checks of compose.yaml (via `docker compose config`), repo hygiene and host secrets.
# Never starts containers. Exits 0 when all checks pass.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo" || exit 1
FLEET_SECRETS_DIR="${FLEET_SECRETS_DIR:-${ORCA_FLEET_SECRETS:-/etc/orca-fleet}}"
export ORCA_FLEET_SECRETS="$FLEET_SECRETS_DIR"
# shellcheck source=preflight.sh
. "$repo/scripts/preflight.sh"
fail=0
bad() { echo "FAIL: $*" >&2; fail=1; }

# 1. Preflight on host secrets
inst=(); for d in instances/*/; do [ -d "$d" ] && inst+=("$(basename "$d")"); done
[ "${#inst[@]}" -gt 0 ] || bad "no instances/<name>/ directories"
[ "${#inst[@]}" -gt 0 ] && { fleet_preflight "$FLEET_SECRETS_DIR" "${inst[@]}" || fail=1; }

# 2. compose.yaml must exist and validate. --no-env-resolution keeps env_file contents out of the output.
if [ ! -f compose.yaml ]; then bad "compose.yaml does not exist"; exit 1; fi
cfg=$(docker compose config --format json --no-env-resolution 2>&1) || { bad "docker compose config failed: $cfg"; exit 1; }
q() { jq -r "$1" <<<"$cfg"; }
qb() { jq -e "$1" <<<"$cfg" >/dev/null 2>&1; }

# 3. Per-instance structure
orcas=$(q '.services | keys[] | select(startswith("orca-"))')
[ -n "$orcas" ] || bad "no orca-* services"
for want in personal-main work-dev-1 work-prod-1; do
  echo "$orcas" | grep -qx "orca-$want" || bad "service orca-$want missing"
done
images=$(q '[.services | to_entries[] | select(.key|startswith("orca-")) | .value.image] | unique | length')
[ "$images" = 1 ] || bad "orca-* services do not all use the same image ($images distinct)"
for s in $orcas; do
  n=${s#orca-}
  [ -d "instances/$n" ] || bad "$s has no instances/$n/ directory"
  [ -f "instances/$n/CLAUDE.md" ] || bad "instances/$n/CLAUDE.md missing"
  qb ".services[\"ts-$n\"]" || bad "sidecar ts-$n missing"
  [ "$(q ".services[\"$s\"].network_mode")" = "service:ts-$n" ] || bad "$s network_mode is not service:ts-$n"
  [ "$(q ".services[\"$s\"].depends_on[\"ts-$n\"].condition")" = service_healthy ] || bad "$s must depend_on ts-$n with condition service_healthy"
  # Sidecar-down guarantee: no alternative network path may exist
  qb ".services[\"$s\"] | has(\"ports\") or has(\"networks\")" && bad "$s has ports:/networks: (would bypass sidecar)"
  qb ".services[\"ts-$n\"] | has(\"ports\")" && bad "ts-$n publishes ports"
  qb ".services[\"ts-$n\"].healthcheck.test | tostring | test(\"tailscale\")" || bad "ts-$n healthcheck does not use tailscale status"
  qb ".services[\"ts-$n\"].environment.TS_EXTRA_ARGS | test(\"--advertise-tags=tag:\")" || bad "ts-$n has no --advertise-tags"
  [ "$(q ".services[\"ts-$n\"].environment.TS_USERSPACE")" = false ] || bad "ts-$n must set TS_USERSPACE=false (kernel mode)"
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
# Tier tags
for pair in "personal-main:tag:orca-personal" "work-dev-1:tag:orca-work-dev" "work-prod-1:tag:orca-work-prod"; do
  qb ".services[\"ts-${pair%%:*}\"].environment.TS_EXTRA_ARGS | contains(\"--advertise-tags=${pair#*:}\")" || bad "ts-${pair%%:*} lacks tag ${pair#*:}"
done

# 4. No secrets tracked or present under instances/
if git ls-files | grep -E '\.(env|key|pem)$' >/dev/null; then bad "secret-like file tracked by git"; fi
if find instances -type f ! -name CLAUDE.md ! -name README.md | grep . >/dev/null; then bad "unexpected files under instances/ (secrets belong in $FLEET_SECRETS_DIR)"; fi

[ "$fail" = 0 ] && echo "OK: fleet checks passed"
exit "$fail"
