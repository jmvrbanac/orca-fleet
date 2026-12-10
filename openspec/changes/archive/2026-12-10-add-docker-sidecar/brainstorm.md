<!--
Raw capture of superpowers:brainstorming output.

This file captures the brainstorming skill's output as-is, with no enforced structure.
The skill's natural output is usually a decision-log format (background → decision chain Q1-Qn → design trade-offs),
but it may be organized differently depending on the conversation.

design.md extracts from this file and reorganizes it into a structured design document.

Do not copy this file's content into design.md — design.md is an independently
restructured artifact; the two complement each other without overlapping.
-->

Captured from the verbal design discussion and a hands-on spike in the session that preceded
`/opsx:propose` (the interactive brainstorming skill was not re-run; the 5 promotion criteria in
CLAUDE.md were met by that conversation and the user acked promotion).

# Background

Question that started it: "would it make sense to do something other than docker compose here? What
if my projects require docker?"

Current state (read from the repo):
- `scripts/gen-compose.sh` emits, per instance, a `ts-<name>` Tailscale sidecar and an `orca-<name>`
  container with `network_mode: service:ts-<name>`, `user: 1000:1000`, `cap_drop: [ALL]`,
  `no-new-privileges`. No ports published. One private bridge network per sidecar.
- The golden image (`image/Dockerfile`, debian stable-slim) has no Docker CLI and the container has no
  daemon, so a project that does `docker build`, `docker compose up` or Testcontainers cannot run in it.
- Instance config is non-secret files under `fleet/instances/<name>/` (`CLAUDE.md`, `tailscale.env`);
  isolation wiring lives in the generator so `git pull` improves it.
- A previous change (`multiple-orca-instances`) is still in progress; `openspec/specs/` is empty, so
  this change cannot delta-modify existing capabilities and adds a new one.

# Q1: Is Compose the wrong tool?

Decision: no. Compose is only the fleet description (ts + orca pairs). The real gap is "no container
runtime available to the workload inside the instance". That is orthogonal to the orchestrator.
Replacing Compose (Incus system containers, Firecracker/Kata microVMs, one VM per instance) would give
a stronger wall and native Docker but means rewriting the generator, the Tailscale wiring and
`update.sh`. Only worth it if instances become hostile workloads, not merely separated ones.

# Q2: How should an instance get Docker?

Options weighed:
1. Mount the host `/var/run/docker.sock`. Rejected outright: root-equivalent on the host, any instance
   could start containers on the host or touch other instances' volumes. Defeats per-instance
   networks and the prod gate.
2. Sysbox runtime (`runtime: sysbox-runc`). Cleanest (Docker inside without privileged) but needs a
   host install + daemon restart, kernel-7.3 support unknown, upstream maintenance slow since the
   Docker acquisition, and it manages capabilities itself (conflicts with `cap_drop: ALL`).
3. Rootless DinD sidecar per instance (`docker:dind-rootless`), sharing the instance's network
   namespace. Keeps `orca-*` exactly as hardened as today; the privileged part is a separate,
   disposable container. Chosen to try first.
4. Rootless Podman in the image. No daemon, but needs userns + `/dev/fuse` and some compose-based
   workflows break. Not pursued.

# Q3: Does rootless DinD actually work on this host? (spike)

Ran a throwaway compose project in the session scratchpad (never touched the live fleet): an Alpine
netns holder standing in for `ts-<name>`, a `docker:dind-rootless` sidecar sharing it, and a client with
orca's hardening (uid 1000, `cap_drop: ALL`, `no-new-privileges`).

Findings:
- Host has `kernel.apparmor_restrict_unprivileged_userns=1` (Ubuntu default). `privileged: true` and
  AppArmor-unconfined both fail: `rootlesskit: fork/exec /proc/self/exe: operation not permitted`.
- `apparmor=docker-default` gets past that but then needs `/dev/net/tun`, then fails
  `failed to share mount point: /: permission denied` (docker-default denies the mounts).
- Fix: a custom AppArmor profile that grants `userns,` and is otherwise `flags=(unconfined)`:

  ```
  abi <abi/4.0>,
  include <tunables/global>
  profile dind-rootless flags=(attach_disconnected,mediate_deleted,unconfined) {
    userns,
  }
  ```
  Loaded by the user with `sudo apparmor_parser -r` (sudo needs a real tty; `!` in the CLI does not
  provide one). With `privileged: true` + `security_opt: ["apparmor=dind-rootless"]` the daemon came up
  (overlayfs driver, cgroup v2).
- Postgres 18 in the inner daemon, `-p 5432:5432`: `nc localhost 5432` from the hardened client
  succeeded because client and sidecar share one netns; `psql` returned the inserted row.
- State: recreating the dind sidecar kept the named volume at `/home/rootless/.local/share/docker`;
  a fresh Postgres on the `pgdata` volume returned the same row. (The old inner container stops with
  the sidecar and has no restart policy unless set.)
- Resource limits: `docker run --memory 64m` inside gave no `memory.max` in the inner cgroup; the
  memory controller is not delegated, so inner limits are not enforced.
- The daemon listened on `tcp://:2375` with no TLS inside the shared netns.

# Q4: What follows from the spike?

- Exposure (the important one): in the real fleet the shared netns belongs to the Tailscale sidecar, so
  an unauthenticated `:2375` and any published inner ports (`0.0.0.0:5432`) would be reachable from the
  tailnet, gated only by the ACL. Requirement: daemon API on loopback only; default publish IP for
  inner containers loopback.
- Sidecar is more trusted than anything in the fleet today (privileged + profile is otherwise
  unconfined). Keep it opt-in per instance and off prod by default.
- Memory/CPU can't be bounded per inner container, so bound the sidecar as a whole in compose.
- The AppArmor profile is a host change that does not survive reboot unless installed under
  `/etc/apparmor.d/`; the repo needs a profile file, an installer script (sudo, like
  `setup-secrets.sh`) and a preflight check so `up.sh` fails clearly instead of a cryptic
  `rootlesskit` error.
- The orca image needs a Docker CLI (+ compose plugin); it has none.

# Agreed approach

Keep Compose. Add an opt-in per-instance `docker` capability implemented as a rootless DinD sidecar
sharing the instance's Tailscale netns, a shipped AppArmor profile + installer + preflight, a Docker CLI
in the golden image, generator + `check-fleet.sh` support, and docs. No `docker.sock` mount, ever.

# Open items carried forward (owner / impact)

- Not yet tested against a real `ts-<name>` netns (Tailscale firewall rules, tailnet reachability of
  inner ports). Owner: implementer, first spike task. Impact: could change the loopback-bind design.
- Whether `dockerd --ip 127.0.0.1` and `-H tcp://127.0.0.1:2375` can be passed through the
  `docker:dind-rootless` entrypoint as designed. Owner: implementer, first spike task.
- Tightening the profile below `flags=(unconfined)`. Owner: implementer, stretch task; not blocking.
- Testcontainers (Ryuk, host resolution) not tried. Owner: implementer; not blocking.
- Hosts without AppArmor or without the userns restriction. Owner: design Open Questions.
