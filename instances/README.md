# Instances

Each directory here is one Orca instance. It holds only non-secret config (today: `CLAUDE.md`,
mounted read-only at `/home/orca/.claude/CLAUDE.md`). Never put secrets here.

## Add an instance

1. Create `instances/<name>/CLAUDE.md`.
2. Create the host secrets in `${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/<name>/` (`ts.env`, `ssh/`, `tokens.env`; see `docs/host-secrets.md`). The Tailscale key must carry the instance's tag.
3. Copy an existing `ts-<name>` / `orca-<name>` service pair and its three volumes (`<name>-ts`, `<name>-claude`, `<name>-worktrees`) in `compose.yaml`; change the name and the `--advertise-tags` tag.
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
