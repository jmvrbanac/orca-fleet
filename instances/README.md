# Instances

Each directory here is one Orca instance. It holds only non-secret config: `CLAUDE.md`
(mounted read-only at `/home/orca/.claude/CLAUDE.md`) and `tailscale.env` (the instance's
`TS_EXTRA_ARGS=--advertise-tags=tag:...`, read by its sidecar). Never put secrets here.

## Add an instance

1. Create `instances/<name>/CLAUDE.md` and `instances/<name>/tailscale.env` (one line: `TS_EXTRA_ARGS=--advertise-tags=tag:<tier-tag>`).
2. Create the host secrets in `${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/<name>/` (`ts.env`, `ssh/`, `tokens.env`; see `docs/host-secrets.md`). The Tailscale key must carry the instance's tag.
3. Copy an existing `ts-<name>` / `orca-<name>` service pair, its three volumes (`<name>-ts`, `<name>-claude`, `<name>-worktrees`) and its own network `<name>` (under top-level `networks:`, attached to only `ts-<name>`) in `compose.yaml`; change the name everywhere (including the `tailscale.env` path).
4. Run `scripts/check-fleet.sh`, then `scripts/up.sh -d`.

No image change is needed.

## "As me" vs "own principal"

There is no code or config difference. Whether an instance acts as you or as its own bot is
only which credentials are in its `tokens.env` and `ssh/`: put your own keys and tokens there
to act as you, or a bot account's to act as that principal.

## Notes

- Only `scripts/up.sh` enforces the host-secrets preflight. Other `docker compose` subcommands bypass it.
- `docker compose config` prints `env_file` secrets in clear text. Never paste its output; use `--no-env-resolution`.
- After restarting a sidecar, restart the matching `orca-<name>` container too (stale network namespace).
