# orca-fleet

Unofficial fleet manager for [Orca](https://onorca.dev): isolated `orca serve` instances in Docker, each behind its own Tailscale sidecar.

> **Unofficial, use at your own risk.** This project is not affiliated with or endorsed by Orca
> (onorca.dev), Anthropic or Tailscale. The image downloads their software from their official release
> channels at build time, under their own terms. The repository contains none of it; the published image
> on GHCR does (Orca and the Claude CLI), so check their terms before reusing that image. Licensed under
> [Apache 2.0](LICENSE).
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
- `examples/` reference config you copy: `instances/<name>/` (`CLAUDE.md`, `tailscale.env`) and `policy.hujson`
- `fleet/` **your** config, created by `scripts/init-fleet.sh`; git-ignored, so `git pull` never conflicts with it
- `compose.yaml` generated from `fleet/` by `scripts/gen-compose.sh`; git-ignored, do not edit
- `scripts/` startup, update and offline checks

## Quick start

1. `scripts/init-fleet.sh`, then edit `fleet/policy.hujson` (your Tailscale login) and `fleet/instances/*`. Drop or rename instances you do not want ([docs/instances.md](docs/instances.md)).
2. `scripts/setup-secrets.sh` creates the host secrets layout in `/etc/orca-fleet` (use `--dry-run` to preview), then fill in what it lists: [docs/host-secrets.md](docs/host-secrets.md)
3. Apply the tailnet policy: [docs/acl.md](docs/acl.md)
4. Run the offline checks: `scripts/check-all.sh`
5. Start the fleet: `scripts/up.sh -d` (never `docker compose down -v`). On first run it generates `compose.yaml` and pulls the published image (`ghcr.io/jmvrbanac/orca-fleet`, amd64 and arm64) if it is missing. Set `ORCA_IMAGE_SOURCE=local` in `.env` to build it from `image/` instead ([docs/upgrade.md](docs/upgrade.md)).

## Docs

- [docs/host-secrets.md](docs/host-secrets.md) secrets layout, modes, ownership, preflight
- [docs/docker.md](docs/docker.md) opt-in nested Docker per instance (`docker.env`)
- [docs/instances.md](docs/instances.md#shell-customisation-bashrc_extra) optional per-instance shell file (`bashrc_extra`)
- [docs/upgrade.md](docs/upgrade.md) upgrading without losing state
- [docs/acl.md](docs/acl.md) tags, tiers and the policy
- [docs/prod-approval.md](docs/prod-approval.md) how the prod approval gate works
- [docs/prod-approval-test.md](docs/prod-approval-test.md) manual test script for it
- [docs/acceptance.md](docs/acceptance.md) user-run acceptance runbook and static checks

## Docker in an instance (optional)

An instance gets its own Docker daemon (a privileged `dind-<name>` sidecar, loopback only, state in a
per-instance volume) only if `fleet/instances/<name>/docker.env` exists. It needs a one-time host
AppArmor profile (`scripts/setup-apparmor.sh`) and is not recommended for prod instances. See
[docs/docker.md](docs/docker.md).

## Updating

`scripts/update.sh` pulls the latest repo (`git pull --ff-only`), runs the offline checks, regenerates
`compose.yaml`, refreshes the sidecar images, pulls the latest published image (or rebuilds it with
`ORCA_IMAGE_SOURCE=local`), runs `check-image.sh`, and recreates the containers. Instance state lives in volumes and is kept. Use
`--dry-run` to see the steps and `--no-pull` if you already updated the checkout. Never use
`docker compose down -v`.

To give chosen instances Go, Rust, pyenv/Python and npm, put `orca-fleet/dev:latest` in `fleet/instances/<name>/image` and
run `scripts/update.sh` (not for prod instances); see [docs/instances.md](docs/instances.md#choosing-an-image-per-instance-image)
and [docs/upgrade.md](docs/upgrade.md#dev-image).

Your config in `fleet/` is never touched by a pull. Because it started as a copy of `examples/`,
`update.sh` also tells you when `examples/` changed upstream since you ran `init-fleet.sh` (for
example, an improved prod instruction file), so you can merge what you want. Isolation wiring
(networks, read-only mounts, healthchecks) is in the generator, so it updates automatically.
Dependabot (`.github/dependabot.yml`) proposes bumps for the Tailscale image pin and the base OS image.
The Orca and Claude CLI versions are `ARG`s in `image/Dockerfile` and are bumped by hand ([docs/upgrade.md](docs/upgrade.md)).

## Adapting it

`personal-main`, `work-dev-1` and `work-prod-1` are the reference tiers in `examples/`. Rename or add
instances in `fleet/` ([docs/instances.md](docs/instances.md)). Before the first start, replace the
`you@example.com` placeholder in `fleet/policy.hujson` (`scripts/up.sh` refuses to run until you do).
Secrets never live in this repo; they live on the host (see [docs/host-secrets.md](docs/host-secrets.md)).

## Known limitations

- The prod approval gate is enforced by the agent's instructions only (see [docs/prod-approval.md](docs/prod-approval.md)).
- The dev-to-prod handoff transport is an open decision, documented in the same file.
- The opt-in Docker sidecar (`docker.env`) runs a privileged container under a non-confining AppArmor profile; see [docs/docker.md](docs/docker.md) and [SECURITY.md](SECURITY.md) before enabling it.
- Per-instance Claude config contents (task 3.3) are left to you.
- The live acceptance steps (tailnet apply, bring-up, handoff test) are user-run; see [docs/acceptance.md](docs/acceptance.md).
  Offline checks (`scripts/check-all.sh`) do not prove them.

## Design history

`openspec/` holds the design record (proposal, design, specs, plan, verify, retrospective) for each
change. It is kept for context, not required to use the project.

## Contributing and security

See [CONTRIBUTING.md](CONTRIBUTING.md). Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).
