# Security policy

## Reporting a vulnerability

Please do not open a public issue for a security problem. Use GitHub's private vulnerability
reporting for this repository (Security tab, "Report a vulnerability"). Include what you found,
how to reproduce it, and the version or commit.

This is a small, best-effort project: expect an acknowledgement, not an SLA.

## Threat model

What the project tries to guarantee:

- Instances do not share identity or state: separate SSH keys, tokens, Claude config and volumes.
- Tailnet ACLs deny personal <-> work in both directions; per-instance Docker networks close the same wall on the host.
- No secrets in the repo or the image; secrets are host files mounted read-only.

What it does not guarantee:

- **The prod approval gate is not enforced.** It is an instruction to the prod agent
  (`examples/instances/work-prod-1/CLAUDE.md`). A bug or prompt injection can bypass it. Scope the prod
  instance's credentials as if the gate did not exist.
- `env_file` secrets become container environment variables, visible to anything running in the container.
- The ACL check (`scripts/check-acl.sh`) is a local convenience subset; Tailscale's own evaluation is authoritative.
- A compromised Docker host, or anyone with access to `/etc/orca-fleet`, defeats all isolation.
- **The opt-in Docker sidecar weakens the per-instance wall.** An instance with `docker.env` gets a `dind-<name>`
  container that runs `privileged: true` under an AppArmor profile that confines nothing beyond allowing user
  namespaces (`flags=(unconfined)`, see `host/apparmor/orca-fleet-dind`). The daemon inside is rootless (uid 1000), the host
  Docker socket is never mounted, and the API and inner published ports stay on loopback of the shared network
  namespace, but a container escape from a privileged container is a host-level risk. Anything running as the agent
  can start inner containers through that API, with the instance's network egress. Publishing an inner port on
  `0.0.0.0` on purpose exposes it to the tailnet. Do not enable it on the prod instance (`up.sh` warns), keep the
  instance's credentials narrow, and read [docs/docker.md](docs/docker.md) before turning it on.

## Handling secrets

Never commit auth keys, SSH keys or tokens. `.gitignore` blocks common patterns, but it is a net, not a guarantee.
If you committed one, revoke it first, then clean history.
