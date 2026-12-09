#!/usr/bin/env bash
# Source me. resolve_fleet_dir sets FLEET (absolute path of the fleet directory to act on):
#   $FLEET_DIR if set, else ./fleet if it exists, else ./examples (so offline checks and CI work
#   on a fresh clone). FLEET_IS_EXAMPLE=1 when it fell back to examples.
resolve_fleet_dir() {
  local repo; repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  FLEET_IS_EXAMPLE=0
  if [ -n "${FLEET_DIR:-}" ]; then FLEET="$FLEET_DIR"
  elif [ -d "$repo/fleet" ]; then FLEET="$repo/fleet"
  else FLEET="$repo/examples"; FLEET_IS_EXAMPLE=1; fi
  FLEET="$(cd "$FLEET" 2>/dev/null && pwd)" || { echo "fleet dir $FLEET not found (run scripts/init-fleet.sh)" >&2; return 1; }
}
# require_real_fleet: for commands that start things; refuses the examples fallback.
require_real_fleet() {
  resolve_fleet_dir || return 1
  if [ "$FLEET_IS_EXAMPLE" = 1 ]; then
    echo "no fleet/ directory yet: run scripts/init-fleet.sh, then edit fleet/ (see README)" >&2; return 1
  fi
}
