## Why

Running several Orca agents today means sharing one machine identity, so work and personal credentials mix and production keys sit beside everyday dev keys. A fleet of isolated `orca serve` instances, each with its own SSH keys, Claude config and bot identity, lets the user run work and personal bots side by side, with a stricter tier for production deployment. Reaching them all over Tailscale from one IDE keeps them usable from anywhere and lets the fleet grow onto a VPS or work machine later.

## What Changes

New, from an empty repo (no existing behavior is modified):

- A **golden image** (one Dockerfile) with `orca serve`, the Claude CLI and common tools. It carries no secrets, identity or state.
- A **docker-compose fleet**: each instance is an `orca` service plus a Tailscale sidecar, with non-secret config in `instances/<name>/` and secrets as per-instance files on the host (`chmod 600`, outside the repo, mounted read-only).
- A **Tailscale ACL policy** in the repo, on one tailnet for day 1. Tags separate personal, work-dev and work-prod, and work and personal cannot reach each other.
- A **prod handoff approval flow**: the prod bot summarizes an incoming handoff, waits, and acts only on the user's `approve` in its Orca session.

Out of scope for day 1: scheduled upgrades, a network-enforced approval gate, secret managers, separate tailnets, VPS or work-machine hosts.

## Capabilities

### New Capabilities
- `golden-image`: the shared base image: contents, no baked-in secrets/identity/state, manual upgrade by recreating containers.
- `fleet-instances`: compose layout, per-instance config and secrets mounts, named volumes, and the "as me" vs "own principal" identity modes.
- `tailnet-isolation`: Tailscale sidecar per instance, tags per tier, and ACLs that wall work from personal and allow dev to reach prod.
- `prod-handoff-approval`: the approve/reject-on-whole-handoff behavior of the prod bot.

### Modified Capabilities

None. `openspec/specs/` is empty.

## Impact

- New files only: `Dockerfile`, compose files, `instances/`, the ACL policy, and the prod-bot instruction file. Nothing existing changes.
- Depends on Tailscale (an auth key and tag per instance) and on `orca serve` pairing from the user's IDE.
- Risks: the prod approval gate is agent behavior, not enforced, so prod credentials must stay narrow. Whether one IDE can hold many paired servers is unverified, and a spike should settle it early.
