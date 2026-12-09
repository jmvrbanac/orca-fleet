# Instances

Your fleet config lives in `fleet/` (git-ignored; create it with `scripts/init-fleet.sh`, which copies
`examples/`). Each directory under `fleet/instances/` is one Orca instance. It holds only non-secret
config: `CLAUDE.md` (mounted read-only at `/home/orca/.claude/CLAUDE.md`) and `tailscale.env` (one line,
`TS_EXTRA_ARGS=--advertise-tags=tag:...`, read by the instance's sidecar). An instance may also have an optional `docker.env` (non-secret `DIND_MEM_LIMIT` / `DIND_CPUS`, may be empty) that
turns on its Docker sidecar; see [docker.md](docker.md). Never put secrets here.

`compose.yaml` is generated from this directory by `scripts/gen-compose.sh` (run by `up.sh` and
`update.sh`). Do not edit it.

## Add an instance

1. Create `fleet/instances/<name>/CLAUDE.md` and `fleet/instances/<name>/tailscale.env`
   (lowercase letters, digits and hyphens in `<name>`). Copy an existing instance to start.
2. Create the host secrets in `${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/<name>/` (`ts.env`, `ssh/`, `tokens.env`;
   see `docs/host-secrets.md`). The Tailscale key must carry the instance's tag.
3. Add the tag to `tagOwners`, and the ACL rules you want, in `fleet/policy.hujson` (`docs/acl.md`).
4. Run `scripts/check-fleet.sh`, then `scripts/up.sh -d`.

No image or compose change is needed. To drop an instance, remove its directory (its volumes stay until you delete them).

## "As me" vs "own principal"

There is no code or config difference. Whether an instance acts as you or as its own bot is
only which credentials are in its `tokens.env` and `ssh/`: put your own keys and tokens there
to act as you, or a bot account's to act as that principal.

## Notes

- Only `scripts/up.sh` enforces the host-secrets preflight. Other `docker compose` subcommands bypass it.
- `docker compose config` prints `env_file` secrets in clear text. Never paste its output; use `--no-env-resolution`.
- After restarting a sidecar, restart the matching `orca-<name>` container too (stale network namespace). With Docker enabled, recreate `dind-<name>` as well.
- Version your config privately with `git init` inside `fleet/`.
