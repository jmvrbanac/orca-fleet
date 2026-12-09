<!--
Raw capture of superpowers:brainstorming output.

This file captures the brainstorming skill's output as-is, with no enforced structure.
The skill's natural output is usually a decision-log format (background → decision chain Q1-Qn → design trade-offs),
but it may be organized differently depending on the conversation.

design.md extracts from this file and reorganizes it into a structured design document.

Do not copy this file's content into design.md — design.md is an independently
restructured artifact; the two complement each other without overlapping.
-->

# Brainstorm: multiple Orca instances (fleet)

Working notes were kept in `ideation/multiple-orca-instances.md` during the conversation. This is the decision log.

## Background

The user wants a docker-compose setup running many `orca serve` instances. Each has its own SSH keys, Claude config dir, etc. All are reachable over Tailscale so the fleet can live on different hosts and be addressed uniformly. A patched, current **golden image** is the base. Some instances act **as the user** (their GitHub/Linear/Slack); others act as **their own addressable principal** (bot user or app).

Assumptions confirmed by use: "Orca" is the worktree/agent-terminal app with `orca serve` (not the GNOME screen reader at `/usr/bin/orca` on the dev machine). "Cluster" means a loosely coupled fleet, not a scheduler.

## Decision chain

**Q1. What are the concrete use cases?**
Two groups: **work** and **personal**. Within work, bots differ by credentials: **production deployment** vs **normal dev**. Implied tiers: personal / work-dev / work-prod.

**Q2. Can bots hand off to each other?**
Yes. Work bots must **not** hand off to or talk to personal bots. Within work, dev may hand off to prod, but **prod handoffs require the user's approval**.

**Q3. Can one Orca IDE control the whole fleet?**
Research ([Remote Orca Servers docs](https://www.onorca.dev/docs/remote-servers)): `orca serve` is paired from the IDE via Settings → Remote Orca Servers → Add Server, named per entry. Remote sessions use the server's PATH, home and credentials (fits per-container identity). Unverified: whether one IDE holds many paired servers at once. User's view: it works as long as the IDE host can reach the tailnets. This raised separate tailnets for work/personal; a device is normally in one tailnet at a time.
- **Decision**: day 1 is **one tailnet**; wall enforced by ACLs on tags. Design must not preclude separate tailnets later.

**Q4. Where does the fleet run?**
Day 1: the user's machines at home. Later: a VPS and/or work machine. Adding a host must be cheap.

**Q5. Secrets.** Options weighed: (1) plain per-instance files on host, (2) `sops`+`age` in repo with per-tier recipients, (3) external manager.
- **Decision**: option 1 for day 1 (user tightly controls each host). Revisit option 2 when a VPS/work machine joins.

**Q6. Golden image upgrades.**
- **Decision**: one Dockerfile, no secrets/identity/state in the image, state in named volumes, **manual upgrade** (pull, recreate). Scheduled upgrades are a follow-up.

**Q7. How does each instance join the tailnet?** Options: (A) Tailscale sidecar per instance, (B) `tailscaled` in the Orca container, (C) one node per host.
- **Decision**: **A**. Orca container uses `network_mode: service:ts-<name>`; sidecar joins with a tagged auth key. B rejected (heavier image, mixed concerns). C rejected (all bots share one ACL identity, breaks tier isolation).

**Q8. How is the prod handoff approval enforced?** Options: (A) a small gate service on the prod instance, network-enforced; (B) the prod agent holds the handoff and asks the user; (C) a native Orca feature, if any (none found in docs/CLI skill).
- User wants a **single approve/reject on the whole handoff**, not per-action.
- **Decision**: **B** for day 1. The prod agent summarizes (sender, ask, what it would touch), stops, and acts only on `approve` typed by the user in its Orca session. Bot messages never count as approval. `reject` declines and notifies the sender.
- Known weakness, flagged to the user: this gate is agent behavior, not enforced; a mistake or prompt injection could bypass it. Mitigation: keep the prod bot's credentials narrowly scoped. Deferred hardening: network-enforced gate (dev tag reaches only a gate port) with Slack/CLI/web approval.

## Proposed layout (Claude's call, accepted as part of day-1 scope)

- One compose project; each instance = `orca` service + `ts-<name>` sidecar.
- `instances/<name>/` holds non-secret config (tags, Claude config contents, `CLAUDE.md`). Secrets live on the host outside the repo (e.g. `/etc/orca-fleet/<name>/`: SSH keys, tokens, Tailscale auth key), mounted read-only.
- Per-instance named volumes for worktrees and Claude state.
- "As me" vs "own principal" is only which credentials are mounted.
- Tailscale ACL policy file kept in the repo.

## Day-1 scope

- **In**: golden image (Dockerfile), compose files + per-instance config, Tailscale sidecars, ACL policy file, prod-bot instruction file for the approval flow.
- **Out**: scheduled upgrades, network-enforced approval gate, secret managers, separate tailnets, VPS/work-machine hosts.

## Acceptance criteria

1. Two instances (one personal, one work) start from the same image, each on the tailnet under its own tag.
2. The user's IDE pairs with both; sessions use each instance's own keys and Claude config.
3. ACLs block work↔personal traffic and allow dev→prod within work.
4. A handoff to the prod bot stops and waits for the user's `approve` before acting.

The user approved this scope and asked to run `/opsx:propose`.

## Remaining unknowns

- Can one Orca IDE hold many paired servers at once? Owner: Claude, via an early spike (pair the IDE with two test containers). If not: a thin addressing layer or one IDE per group; the image/compose/ACL design is unchanged.
- Does Orca have a native handoff-approval feature? Owner: Claude, quick check. If yes, it could replace the agent-behavior gate.
