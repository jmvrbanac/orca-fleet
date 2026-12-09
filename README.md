# orca-cluster

A fleet of Orca server instances (`personal-main`, `work-dev-1`, `work-prod-1`) built from one
golden image. Each instance runs behind its own Tailscale sidecar with its own tag, SSH keys,
tokens and Claude config. Tailnet ACLs keep personal and work apart on the tailnet, per-instance Docker networks close the same wall on the Docker host, and the prod bot waits for
your explicit `approve` before acting on a handoff.

## Layout

- `image/` golden image (no secrets or state baked in)
- `compose.yaml` the fleet: a `ts-<name>` sidecar and an `orca-<name>` service per instance
- `instances/<name>/` per-instance Claude config (`CLAUDE.md`)
- `tailscale/policy.hujson` ACL policy with embedded tests
- `scripts/` startup (`up.sh`) and offline checks

## Quick start

1. Put host secrets in `/etc/orca-fleet`: [docs/host-secrets.md](docs/host-secrets.md)
2. Apply the tailnet policy: [docs/acl.md](docs/acl.md)
3. Run the offline checks: `scripts/check-all.sh`
4. Start the fleet: `scripts/up.sh -d` (never `docker compose down -v`)

## Docs

- [docs/host-secrets.md](docs/host-secrets.md) secrets layout, modes, ownership, preflight
- [docs/upgrade.md](docs/upgrade.md) upgrading without losing state
- [docs/acl.md](docs/acl.md) tags, tiers and the policy
- [docs/prod-approval.md](docs/prod-approval.md) how the prod approval gate works
- [docs/prod-approval-test.md](docs/prod-approval-test.md) manual test script for it
- [docs/acceptance.md](docs/acceptance.md) user-run acceptance runbook and static checks
