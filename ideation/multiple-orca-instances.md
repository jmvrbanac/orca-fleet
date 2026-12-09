# Multiple Orca instances (fleet)

Status: brainstorming (not yet a proposal). Nothing here is decided unless marked **Decided**.

## Intent (user's words, condensed)

Run many `orca serve` instances from a docker-compose setup. Each instance has its
own identity and config: its own SSH keys, its own Claude config dir, etc. Every
instance is reachable over Tailscale, so the fleet can be spread across different
hosts and locations and still be addressed uniformly. Instances are for different
purposes.

Identity has two modes:

- **As me**: the instance acts as the user (their GitHub, Linear, Slack, ...).
- **As its own principal**: the instance acts as a separate user or app that can
  be addressed (a GitHub machine user/app, a Linear bot, a Slack app, ...).

A **golden image** is wanted: patched, kept up to date, and the base for every instance.

## Concrete use cases (user's words, condensed)

- Two top-level groups of bots: **work** and **personal**.
- Within work, bots differ by credentials and privilege, e.g. **production
  deployment** users vs. **normal dev** users (different keys).

Implied trust tiers (my reading, to confirm): personal / work-dev / work-prod.

## Isolation / handoff rules

- **Decided**: bot-to-bot handoff is allowed.
- **Decided**: work bots cannot hand off to, or talk to, personal bots (hard wall
  between the work and personal groups, enforced at the network level, not by convention).
- **Decided**: handoff within work is allowed, but a handoff **to a prod bot requires the user's approval** before the prod bot acts.
- **Decided**: approval is a single approve/reject decision on the **whole handoff**, not per-action in the IDE.
- **Decided (day 1)**: approval gate is **approach B**: the prod agent itself holds an
  incoming handoff and asks the user to approve/reject it as a whole. Nothing new is built.
  Known weakness (flagged to user): the gate is agent behavior, not enforced, so a
  mistake or prompt injection could bypass it. Mitigation to design: keep the prod bot's
  credentials narrowly scoped. Deferred hardening: a network-enforced gate service
  (dev tag may reach only a gate port, not `orca serve`), approve via Slack/CLI/web.

## Single-IDE control (research notes)

Goal: control the whole fleet from one Orca IDE.

- Orca documents a headless `orca serve` plus pairing: generate a pairing link, then
  add it in the client under Settings -> Remote Orca Servers -> Add Server, with a name per entry
  ([docs](https://www.onorca.dev/docs/remote-servers)).
- Remote sessions use the *server's* PATH, home and credentials, not the client's. That
  fits per-container keys and Claude config.
- Unverified: whether one client can hold many servers at once and how well it handles
  a dozen. Needs a hands-on test before we design around it.

- User's position: multi-server in one IDE should work as long as the IDE host can reach
  **multiple Tailscale networks**. This implies work and personal may be **separate tailnets**,
  not one tailnet with ACLs (to confirm). If so, the work/personal wall comes from tailnet
  separation itself. Constraint to solve: a device normally sits in one tailnet at a time.

## Working assumptions (to confirm)

- "Orca" = the worktree / agent-terminal app (`orca serve`), not the GNOME screen
  reader that `/usr/bin/orca` currently resolves to on the dev machine.
- "Cluster" = a loosely coupled fleet, not a scheduler/orchestrated cluster.

## Hosts

- Day 1: the user's own machines at home.
- Later: a VPS and/or a work machine. Design should make adding a host cheap
  (same compose files and image, host-specific config only).

## Proposed layout (Claude's call, not yet agreed)

- One compose project; each instance = an `orca` service + a `ts-<name>` sidecar.
- Per-instance config: `instances/<name>/` holds non-secret config (tags, Claude config
  dir contents, `CLAUDE.md`). Secrets live on the host outside the repo, e.g.
  `/etc/orca-fleet/<name>/` (SSH keys, tokens, Tailscale auth key), mounted read-only.
- Per-instance named volumes for worktrees and Claude state.
- Identity mode ("as me" vs own principal) is just which credentials are mounted; no code difference.
- Tailscale ACL policy file kept in the repo.

## Day-1 scope (Decided)

- **In**: golden image (Dockerfile), compose files + per-instance config, Tailscale
  sidecars, Tailscale ACL policy file, prod-bot instruction file for the approval flow.
- **Out**: scheduled/automatic upgrades, network-enforced approval gate, secret managers
  (`sops`/Vault/1Password), separate tailnets, VPS / work-machine hosts.

## Acceptance criteria (Decided)

1. Two instances (one personal, one work) start from the same image, each on the tailnet under its own tag.
2. The user's IDE pairs with both; sessions use each instance's own keys and Claude config.
3. ACLs block work<->personal traffic and allow dev->prod within work.
4. A handoff to the prod bot stops and waits for the user's `approve` before acting.

## Remaining unknowns (with owner)

- Can one Orca IDE hold many paired servers at once? Owner: Claude, via an early spike
  (pair IDE with two test containers). Impact: if no, we need a thin addressing layer
  or one IDE per group; does not change the image/compose/ACL design.
- Does Orca have a native handoff-approval feature? Owner: Claude, quick check.
  Impact: could replace the agent-behavior gate.

## Open questions (earlier list; most now answered above)

- Which concrete instances make up the fleet, and what is each one for?
- How are per-instance secrets (SSH keys, tokens, Claude auth) provisioned and rotated?
- How is the golden image built, patched and rolled out to instances in different places?
- Tailscale model: one sidecar per container vs. tailscaled in-container; ACLs/tags per role.
- Does anything coordinate instances (one Orca addressing another), or are they independent?
- Where does per-instance state live (worktrees, repos, Claude config), and what survives an image upgrade?

## Decisions

- Work and personal are separate groups with no traffic between them.
- Handoff is permitted inside a group.
- **Prod handoff approval flow (day 1)**: prod agent summarizes the handoff, waits, and
  acts only on `approve` typed by the user in its Orca session; bot messages never count
  as approval; `reject` declines and notifies the sender.
- **Tailscale attachment: sidecar per instance** (approach A). Orca container uses
  `network_mode: service:ts-<name>`; sidecar joins with a tagged auth key. Golden image
  contains no Tailscale. Rejected: tailscaled in the Orca container (heavier image, mixed
  concerns); one node per host (all bots share one ACL identity, breaks tier isolation).
- **Golden image, day 1**: one Dockerfile in the repo, no secrets/identity/state in
  the image; state in named volumes. Upgrades are manual (pull new image, recreate).
  **Scheduled/automatic upgrades are a follow-up**, not day 1.
- **Secrets, day 1**: plain per-instance secret files on each host (`chmod 600`, outside
  the repo, mounted read-only). Rationale: user tightly controls each host. Revisit
  (`sops`+`age`, per-tier recipients) when a VPS or work machine joins.
- **Day 1: one tailnet**, with the work/personal wall enforced by ACLs on tags
  (`tag:orca-work-*` vs `tag:orca-personal-*`). Design must not preclude splitting
  into separate tailnets later (tailnet identity should be config, not hard-coded).
