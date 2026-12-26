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

. "$repo/scripts/image-ref.sh"
# Optional secrets directory: <root>/<name>/secrets on the host, looked up here; compose.yaml keeps the variable form.
sroot="${FLEET_SECRETS_DIR:-${ORCA_FLEET_SECRETS:-/etc/orca-fleet}}"
declare -A iref=()
names=(); for d in "$fleet"/instances/*/; do [ -d "$d" ] && names+=("$(basename "$d")"); done
[ "${#names[@]}" -gt 0 ] || { echo "gen-compose: no instances under $fleet/instances" >&2; exit 1; }
for n in "${names[@]}"; do
  [[ "$n" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "gen-compose: bad instance name '$n' (use lowercase letters, digits, hyphens)" >&2; exit 1; }
  [ -f "$fleet/instances/$n/tailscale.env" ] && [ -f "$fleet/instances/$n/CLAUDE.md" ] \
    || { echo "gen-compose: instances/$n needs CLAUDE.md and tailscale.env" >&2; exit 1; }
  # Optional bashrc_extra: when present (even as a dangling symlink) it must resolve to a regular file.
  if [ -e "$fleet/instances/$n/bashrc_extra" ] || [ -L "$fleet/instances/$n/bashrc_extra" ]; then
    [ -f "$fleet/instances/$n/bashrc_extra" ] || { echo "gen-compose: instances/$n/bashrc_extra must be a regular file" >&2; exit 1; }
  fi
  # Optional image: overrides the image of orca-<name> only. Same regular-file rule; parsed by read_image_ref.
  if [ -e "$fleet/instances/$n/image" ] || [ -L "$fleet/instances/$n/image" ]; then
    [ -f "$fleet/instances/$n/image" ] || { echo "gen-compose: instances/$n/image must be a regular file" >&2; exit 1; }
    v="$(read_image_ref "$fleet/instances/$n/image" 2>&1)" || { echo "gen-compose: instances/$n/image: $v" >&2; exit 1; }
    iref[$n]="$v"
  fi
  # Optional secrets directory: when present it must be a real directory, never a symlink.
  if [ -e "$sroot/$n/secrets" ] || [ -L "$sroot/$n/secrets" ]; then
    [ -d "$sroot/$n/secrets" ] && [ ! -L "$sroot/$n/secrets" ] \
      || { echo "gen-compose: $sroot/$n/secrets must be a real directory" >&2; exit 1; }
  fi
done

# Opt-in Docker sidecar: instances/<name>/docker.env (may be empty). Strict parser: KEY=value lines,
# blank lines and # comments only; allowed keys only; never sourced or evaluated.
declare -A dmem=() dcpus=(); any_docker=0
for n in "${names[@]}"; do
  df="$fleet/instances/$n/docker.env"
  [ -f "$df" ] || continue
  any_docker=1; dmem[$n]=4g; dcpus[$n]=2; ln=0
  while IFS= read -r line || [ -n "$line" ]; do
    ln=$((ln+1))
    [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]] && continue
    [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]] \
      || { echo "gen-compose: $df line $ln: expected KEY=value" >&2; exit 1; }
    k="${BASH_REMATCH[1]}"; v="${BASH_REMATCH[2]}"
    case "$k" in
      # Non-zero (0 means "unlimited" to Docker) and a size needs a unit (a bare number is bytes).
      DIND_MEM_LIMIT) [[ "$v" =~ ^0*[1-9][0-9]*[kmg]$ ]] || { echo "gen-compose: $df: bad DIND_MEM_LIMIT '$v' (want a non-zero size with a unit k/m/g, e.g. 4g, 512m)" >&2; exit 1; }; dmem[$n]="$v" ;;
      DIND_CPUS) [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ && "$v" =~ [1-9] ]] || { echo "gen-compose: $df: bad DIND_CPUS '$v' (want a non-zero number, e.g. 2, 1.5)" >&2; exit 1; }; dcpus[$n]="$v" ;;
      *) echo "gen-compose: $df: unknown key $k (allowed: DIND_MEM_LIMIT, DIND_CPUS)" >&2; exit 1 ;;
    esac
  done <"$df"
done

tmp="$(mktemp)" || exit 1; trap 'rm -f "$tmp"' EXIT
# The x-dind anchor is kept only when some instance has docker.env (output is unchanged otherwise).
if [ "$any_docker" = 1 ]; then sed '/^# \(BEGIN\|END\) dind/d' "$repo/scripts/docker-compose.head.yaml" >"$tmp"
else sed '/^# BEGIN dind/,/^# END dind/d' "$repo/scripts/docker-compose.head.yaml" >"$tmp"; fi
for n in "${names[@]}"; do
  tag="$(sed -n 's/.*--advertise-tags=\(tag:[A-Za-z0-9_-]*\).*/\1/p' "$fleet/instances/$n/tailscale.env" | head -n1)"
  tags="$(sed -n 's/.*--advertise-tags=\([^[:space:]]*\).*/\1/p' "$fleet/instances/$n/tailscale.env" | head -n1)"   # every tag, for the prod warning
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
EOT
  [ -n "${iref[$n]:-}" ] && cat >>"$tmp" <<EOT
    image: ${iref[$n]}
EOT
  cat >>"$tmp" <<EOT
    network_mode: service:ts-$n
    depends_on:
      ts-$n:
        condition: service_healthy
EOT
  [ -n "${dmem[$n]:-}" ] && cat >>"$tmp" <<EOT
      dind-$n:
        condition: service_healthy
EOT
  cat >>"$tmp" <<EOT
    env_file: \${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/$n/tokens.env
    environment:
      ORCA_PAIRING_ADDRESS: ts-$n   # MagicDNS name of the sidecar (per-instance, not in the image)
      ORCA_PORT: "6768"
EOT
  [ -n "${dmem[$n]:-}" ] && cat >>"$tmp" <<EOT
      DOCKER_HOST: tcp://127.0.0.1:2375
EOT
  cat >>"$tmp" <<EOT
    volumes:
      - $n-claude:/home/orca
      - $n-worktrees:/home/orca/worktrees
      - \${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/$n/ssh:/home/orca/.ssh:ro
EOT
  [ -d "$sroot/$n/secrets" ] && cat >>"$tmp" <<EOT
      - \${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/$n/secrets:/home/orca/.secrets:ro
EOT
  cat >>"$tmp" <<EOT
      - $ref/instances/$n/CLAUDE.md:/home/orca/.claude/CLAUDE.md:ro
EOT
  [ -f "$fleet/instances/$n/bashrc_extra" ] && cat >>"$tmp" <<EOT
      - $ref/instances/$n/bashrc_extra:/etc/orca/bashrc_extra:ro
EOT
  echo >>"$tmp"
  [ -n "${dmem[$n]:-}" ] || continue
  case "$tags" in *prod*) echo "gen-compose: WARNING: instance $n (${tags}) is a prod instance with Docker enabled (docker.env); dind-$n is a privileged sidecar" >&2 ;; esac
  cat >>"$tmp" <<EOT
  dind-$n:
    <<: *dind
    network_mode: service:ts-$n
    depends_on:
      ts-$n:
        condition: service_healthy
    mem_limit: ${dmem[$n]}
    cpus: "${dcpus[$n]}"
    volumes:
      - $n-docker:/home/rootless/.local/share/docker

EOT
done
{ echo "networks:"; for n in "${names[@]}"; do echo "  $n:"; done
  echo; echo "volumes:"; for n in "${names[@]}"; do printf '  %s-ts:\n  %s-claude:\n  %s-worktrees:\n' "$n" "$n" "$n"
    [ -z "${dmem[$n]:-}" ] || printf '  %s-docker:\n' "$n"; done; } >>"$tmp"
cat "$tmp" >"$out"
