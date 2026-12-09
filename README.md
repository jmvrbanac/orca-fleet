# orca-cluster

> **Unofficial, use at your own risk.** This project is not affiliated with or endorsed by Orca
> (onorca.dev), Anthropic or Tailscale. It downloads their software at build time, under their own
> terms; nothing of theirs is redistributed here. Licensed under [Apache 2.0](LICENSE).
>
> **Read before deploying:** the prod approval gate is *agent behavior*, not a network-enforced
> control. A mistake or prompt injection could bypass it, so keep the prod instance's credentials
> narrowly scoped. See [Known limitations](#known-limitations) and [SECURITY.md](SECURITY.md).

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
4. Start the fleet: `scripts/up.sh -d` (never `docker compose down -v`). On first run it builds the base image from `image/` if it is missing, which downloads Orca and the Claude CLI directly from their publishers.

## Docs

- [docs/host-secrets.md](docs/host-secrets.md) secrets layout, modes, ownership, preflight
- [docs/upgrade.md](docs/upgrade.md) upgrading without losing state
- [docs/acl.md](docs/acl.md) tags, tiers and the policy
- [docs/prod-approval.md](docs/prod-approval.md) how the prod approval gate works
- [docs/prod-approval-test.md](docs/prod-approval-test.md) manual test script for it
- [docs/acceptance.md](docs/acceptance.md) user-run acceptance runbook and static checks

## Updating

`scripts/update.sh` pulls the latest repo (`git pull --ff-only`), runs the offline checks, refreshes
the sidecar images, rebuilds your image on fresh base layers, runs `check-image.sh`, and recreates
the containers. Instance state lives in volumes and is kept. Use `--dry-run` to see the steps and
`--no-pull` if you already updated the checkout. Never use `docker compose down -v`.

If the pull conflicts because you edited tracked files (`tailscale/policy.hujson`,
`instances/*/CLAUDE.md`, `compose.yaml`), commit your edits on a local branch and rebase onto upstream.
Dependabot (`.github/dependabot.yml`) proposes bumps for the Tailscale image pin and the base OS image.
The Orca and Claude CLI versions are `ARG`s in `image/Dockerfile` and are bumped by hand ([docs/upgrade.md](docs/upgrade.md)).

## Adapting it

`personal-main`, `work-dev-1` and `work-prod-1` are the reference tiers. Rename or add instances by
following [instances/README.md](instances/README.md). Before the first start, replace the
`you@example.com` placeholder in `tailscale/policy.hujson` (`scripts/up.sh` refuses to run until you do).
Secrets never live in this repo; they live on the host (see [docs/host-secrets.md](docs/host-secrets.md)).

## Known limitations

- The prod approval gate is enforced by the agent's instructions only (see [docs/prod-approval.md](docs/prod-approval.md)).
- The dev-to-prod handoff transport is an open decision, documented in the same file.
- Per-instance Claude config contents (task 3.3) are left to you.
- The live acceptance steps (tailnet apply, bring-up, handoff test) are user-run; see [docs/acceptance.md](docs/acceptance.md).
  Offline checks (`scripts/check-all.sh`) do not prove them.

## Design history

`openspec/` holds the design record (proposal, design, specs, plan, verify, retrospective) for the
initial change, and `ideation/` the original brainstorm. They are kept for context, not required to use the project.

## Contributing and security

See [CONTRIBUTING.md](CONTRIBUTING.md). Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).
