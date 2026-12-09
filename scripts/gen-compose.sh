#!/usr/bin/env bash
# Generate compose.yaml from a fleet directory: one ts-/orca- pair per instances/<name>/.
#   scripts/gen-compose.sh [--fleet DIR] [--out FILE]
# DIR defaults to $FLEET_DIR, else ./fleet. FILE defaults to ./compose.yaml (git-ignored).
# The isolation wiring (per-instance networks, read-only secret mounts, healthchecks, caps) lives
# here, in the repo, so `git pull` improves it without touching your config.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
fleet="${FLEET_DIR:-$repo/fleet}"; out="$repo/compose.yaml"
while [ $# -gt 0 ]; do
  case "$1" in
    --fleet) fleet="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    *) echo "gen-compose: unknown option $1" >&2; exit 2 ;;
  esac
done
[ -d "$fleet/instances" ] || { echo "gen-compose: no $fleet/instances directory (run scripts/init-fleet.sh)" >&2; exit 1; }
fleet="$(cd "$fleet" && pwd)"
case "$fleet" in "$repo"/*) ref="./${fleet#"$repo"/}" ;; *) ref="$fleet" ;; esac   # path as compose sees it

names=(); for d in "$fleet"/instances/*/; do [ -d "$d" ] && names+=("$(basename "$d")"); done
[ "${#names[@]}" -gt 0 ] || { echo "gen-compose: no instances under $fleet/instances" >&2; exit 1; }
for n in "${names[@]}"; do
  [[ "$n" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "gen-compose: bad instance name '$n' (use lowercase letters, digits, hyphens)" >&2; exit 1; }
  [ -f "$fleet/instances/$n/tailscale.env" ] && [ -f "$fleet/instances/$n/CLAUDE.md" ] \
    || { echo "gen-compose: instances/$n needs CLAUDE.md and tailscale.env" >&2; exit 1; }
done

tmp="$(mktemp)" || exit 1; trap 'rm -f "$tmp"' EXIT
cat "$repo/scripts/docker-compose.head.yaml" >"$tmp"
for n in "${names[@]}"; do
  tag="$(sed -n 's/.*--advertise-tags=\(tag:[A-Za-z0-9_-]*\).*/\1/p' "$fleet/instances/$n/tailscale.env" | head -n1)"
  cat >>"$tmp" <<EOT
  # ---- $n (${tag:-no tag}) ----------------------------------------------------
  ts-$n:
    <<: *tailscale
    hostname: ts-$n
    # Later file wins: host-secret key first, then the non-secret per-instance tag file.
    env_file:
      - \${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/$n/ts.env
      - $ref/instances/$n/tailscale.env
    networks: [$n]   # own private bridge; never shared with another sidecar
    environment:
      TS_HOSTNAME: ts-$n
      TS_STATE_DIR: /var/lib/tailscale
      TS_ENABLE_HEALTH_CHECK: "true"
      TS_LOCAL_ADDR_PORT: 127.0.0.1:9002
      TS_USERSPACE: "false"   # kernel mode (NET_ADMIN + /dev/net/tun); default is userspace
      TS_DEBUG_FIREWALL_MODE: nftables   # the container cannot load the host's iptable_filter module; nftables needs none
    volumes:
      - $n-ts:/var/lib/tailscale

  orca-$n:
    <<: *orca
    network_mode: service:ts-$n
    depends_on:
      ts-$n:
        condition: service_healthy
    env_file: \${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/$n/tokens.env
    environment:
      ORCA_PAIRING_ADDRESS: ts-$n   # MagicDNS name of the sidecar (per-instance, not in the image)
      ORCA_PORT: "6768"
    volumes:
      - $n-claude:/home/orca
      - $n-worktrees:/home/orca/worktrees
      - \${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/$n/ssh:/home/orca/.ssh:ro
      - $ref/instances/$n/CLAUDE.md:/home/orca/.claude/CLAUDE.md:ro

EOT
done
{ echo "networks:"; for n in "${names[@]}"; do echo "  $n:"; done
  echo; echo "volumes:"; for n in "${names[@]}"; do printf '  %s-ts:\n  %s-claude:\n  %s-worktrees:\n' "$n" "$n" "$n"; done; } >>"$tmp"
cat "$tmp" >"$out"
