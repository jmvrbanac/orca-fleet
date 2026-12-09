## Context

The repo is empty apart from OpenSpec scaffolding. The goal is a fleet of `orca serve` containers run with docker-compose on the user's home machines, reachable over Tailscale and controlled from one Orca IDE. Instances fall into three trust tiers: **personal**, **work-dev** and **work-prod**. Each instance carries its own SSH keys, Claude config and bot identity (or acts as the user). Orca documents `orca serve` pairing from the IDE under Settings → Remote Orca Servers, and remote sessions use the server's own PATH, home and credentials, which matches per-container identity.

Constraints: day 1 is a single tailnet and home hosts only; the user tightly controls each host; a VPS or work machine may join later, and separate tailnets may follow.

## Goals / Non-Goals

**Goals:**
- Start isolated instances from one golden image, each with its own credentials and Tailscale identity.
- Wall work from personal at the network layer; allow dev-to-prod handoff inside work.
- Require the user's approve/reject on the whole handoff before the prod bot acts.
- Keep adding a host or an instance cheap: same image and compose files, only host-specific config differs.

**Non-Goals (day 1):**
- Scheduled or automatic image upgrades.
- A network-enforced approval gate.
- Secret managers (`sops`/`age`, Vault, 1Password).
- Separate tailnets for work and personal.
- Hosts other than the user's home machines.

## Decisions

### D1: Tailscale sidecar per instance
- **Choice**: each instance is an `orca` service plus a `ts-<name>` sidecar; the Orca container uses `network_mode: service:ts-<name>`. The sidecar joins with an auth key carrying that instance's tag.
- **Rationale**: the golden image stays free of Tailscale; each bot is its own named node, so ACLs apply per bot; moving to another tailnet only changes the sidecar's auth key.
- **Alternatives considered**: `tailscaled` inside the Orca container (heavier image, mixed concerns, needs `NET_ADMIN` or userspace mode); one Tailscale node per host (all bots share one ACL identity, which breaks tier isolation).

### D2: One tailnet on day 1, ACLs on tags
- **Choice**: tags such as `tag:orca-personal`, `tag:orca-work-dev`, `tag:orca-work-prod`. Work tags and personal tags cannot reach each other; `work-dev` may reach `work-prod`; the user's devices may reach all. The ACL policy file lives in the repo.
- **Rationale**: simplest thing that enforces the wall without extra tailnet administration.
- **Alternatives considered**: separate tailnets per group (stronger wall, but a device is normally in one tailnet at a time, so the IDE host would need two `tailscaled` instances, node sharing, or two IDEs). Deferred, not rejected: the tailnet auth key and tags are per-instance config, not baked in, so the split stays possible.

### D3: Golden image
- **Choice**: one Dockerfile on a current base image with `orca`, the Claude CLI and common tools. No secrets, identity or state in the image. State lives in named volumes. Upgrade is manual: pull or rebuild, then recreate the containers.
- **Rationale**: recreating a container loses nothing, so manual upgrades are safe and simple.
- **Alternatives considered**: scheduled automatic upgrades (the user wants them, but as a follow-up; a restart could interrupt a busy agent, and the prod bot should never restart itself).

### D4: Secrets as per-instance host files
- **Choice**: per-instance files on the host (for example `/etc/orca-fleet/<name>/`), `chmod 600`, outside the repo, mounted read-only. They hold SSH keys, tokens and the Tailscale auth key.
- **Rationale**: the user tightly controls each host; nothing new to run.
- **Alternatives considered**: `sops` + `age` committed to the repo with per-tier recipients (the planned move when a VPS or work machine joins); an external secret manager (extra service and a bootstrap token per host).

### D5: Identity is a credentials choice
- **Choice**: "acts as me" and "acts as its own principal" differ only in which credentials are mounted; there is no code difference. Non-secret config (`CLAUDE.md`, tags, Claude config contents) lives in `instances/<name>/`.
- **Rationale**: one code path; identity changes by swapping a directory.

### D6: Prod handoff approval is agent behavior (approach B)
- **Choice**: the prod bot's instruction file tells it to summarize an incoming handoff (sender, ask, what it would touch), stop, and act only on `approve` typed by the user in its own Orca session. A message from another bot never counts as approval. `reject` declines and notifies the sender. One decision covers the whole handoff.
- **Rationale**: nothing new to build; matches the user's wish for one approve/reject decision.
- **Alternatives considered**: a gate service on the prod instance with network enforcement (dev tag reaches only a gate port; approval via Slack, CLI or web). Stronger, but new code; deferred as hardening. A native Orca approval feature was not found in the docs or CLI skill; a quick re-check is an open item.

### D7: Control from one IDE
- **Choice**: the user pairs each instance in Settings → Remote Orca Servers, one named entry per instance.
- **Rationale**: documented pairing flow; sessions use the server's credentials.
- **Alternatives considered**: a custom addressing layer or one IDE per group, only if the spike shows one IDE cannot hold many servers.

## Risks / Trade-offs

- [Risk] The approval gate is agent behavior, so a mistake or prompt injection could bypass it → Mitigation: keep the prod bot's credentials narrowly scoped; plan the enforced gate as hardening.
- [Risk] One IDE may not hold many paired servers at once → Mitigation: spike early with two test containers; fallback is an addressing layer or one IDE per group, with no change to the image, compose or ACL design.
- [Risk] Plain secret files have no audit trail or rotation → Mitigation: accepted for day 1 on tightly controlled hosts; move to `sops` + `age` when hosts multiply.
- [Trade-off] Two containers per instance (orca + sidecar) → accepted for per-bot ACL identity.
- [Trade-off] Manual upgrades mean a stale image if forgotten → accepted for day 1; scheduled upgrades are the follow-up.
- [Risk] `/usr/bin/orca` on the dev machine is the GNOME screen reader, which can be mistaken for the Orca app → Mitigation: the image installs the right Orca; do not rely on the host binary.

## Migration Plan

Greenfield, so there is nothing to migrate. Order: build the golden image; bring up one personal and one work instance with sidecars; apply the ACL policy; pair both in the IDE; add a prod bot with its instruction file and test an approval. Rollback: stop the compose project; volumes and host secret files remain. Acceptance criteria are listed in the specs.

## Open Questions

- Can one Orca IDE hold many paired servers at once? Unverified, needs the user's IDE; steps in docs/spike-notes.md. Docs imply multiple saved servers work. If not, see D7.
- Does Orca have a native handoff-approval feature? Answered: no. CLI and docs show no human handoff approval (only worker permission prompts and coordinator-owned decision gates), so D6 stands.
- Install and port for `orca serve`? Answered: server-only tarball `orca-server-linux-<x64|arm64>.tar.gz` from the stablyai/orca GitHub releases, extracted to `/opt/orca-server`; run `orca-ide serve --bind 0.0.0.0 --pairing-address <addr>`; default port 6768 (`--port` fixes it). Details in docs/spike-notes.md.
- Exact Tailscale tag names and how the user's own devices are tagged or grouped in the ACL. Resolved: tags are `tag:orca-personal`, `tag:orca-work-dev`, `tag:orca-work-prod`, and the user's devices are `group:orca-admins`; see docs/acl.md and tailscale/policy.hujson.
