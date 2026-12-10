## Context

`gen-compose.sh` generates, per instance, a `ts-<name>` Tailscale sidecar and an `orca-<name>` container sharing its network namespace (`network_mode: service:ts-<name>`), with `cap_drop: [ALL]`, `no-new-privileges` and uid 1000. The golden image has no Docker CLI and nothing runs a daemon, so workloads that need Docker cannot run.

A spike (see `brainstorm.md`) on the target host (Ubuntu, kernel 7.3, Docker 29, cgroup v2) showed:
- `docker:dind-rootless` works only with an AppArmor profile granting `userns,`; the host sets `kernel.apparmor_restrict_unprivileged_userns=1`, which breaks both `privileged` and unconfined.
- Sharing the Tailscale netns makes inner published ports appear on `localhost` for the Orca container, which is what projects expect.
- Inner state survives sidecar recreation when `/home/rootless/.local/share/docker` is a named volume.
- Inner `--memory` limits are not enforced (no delegated memory controller).
- In the shared netns, an unauthenticated `:2375` and inner ports bound to `0.0.0.0` would be reachable from the tailnet.

Stakeholder constraint: instances stay separated from each other and prod stays the most restricted; the repo's rule is "never `down -v`".

## Goals / Non-Goals

**Goals:**
- Let a chosen instance run `docker`, `docker compose` and Testcontainers-style tooling against its own private daemon.
- Keep the Orca container's hardening exactly as today.
- Keep the daemon and inner ports off the tailnet by construction, checkable statically.
- Make the host prerequisite (AppArmor profile) installable and detected with a clear error.
- Be opt-in, additive and free for instances that do not enable it.

**Non-Goals:**
- Replacing Compose or moving to microVMs/Incus.
- Sysbox or rootless Podman support.
- Mounting or proxying the host Docker socket.
- Enforcing per-inner-container resource limits.
- Exposing inner services to the tailnet on purpose (a user can do it with an explicit published port and an ACL rule; not designed here).
- Changing the prod approval gate.

## Decisions

### D1: Rootless DinD sidecar per instance
- **Choice**: `dind-<name>` using a pinned `docker:<ver>-dind-rootless` image, `network_mode: service:ts-<name>`, `privileged: true` with `security_opt: ["apparmor=orca-fleet-dind"]`, `depends_on: ts-<name>` healthy.
- **Rationale**: Proven in the spike; leaves `orca-<name>` untouched; the privileged surface is a separate, replaceable container; no host installs beyond one profile.
- **Alternatives considered**: Host socket mount (root on host, rejected). Sysbox (host install, unknown kernel-7.3 support, conflicts with `cap_drop: ALL`; kept as a future option). Rootless Podman in the image (userns + fuse needs in the agent container, weaker compose compatibility). MicroVMs (rewrite).

### D2: Opt-in via `fleet/instances/<name>/docker.env`
- **Choice**: Presence of the file enables the sidecar. Optional non-secret keys: `DIND_MEM_LIMIT` (default `4g`) and `DIND_CPUS` (default `2`). An empty file is valid.
- **Rationale**: Matches the existing convention of non-secret per-instance env files (`tailscale.env`); no generator-wide flag; `init-fleet.sh` copies of `examples/` stay valid.
- **Alternatives considered**: A global flag (cannot keep prod off). A YAML manifest per instance (new format for one setting).

### D3: Daemon API on loopback inside the shared netns
- **Choice**: Command starting with the word `dockerd` (so the entrypoint's default `0.0.0.0` listener and forward are skipped): `dockerd -H tcp://127.0.0.1:2375 -H unix:///run/user/1000/docker.sock --ip 127.0.0.1 --default-network-opt bridge=com.docker.network.bridge.host_binding_ipv4=127.0.0.1`, plus `DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS="-p 127.0.0.1:2375:2375/tcp"` so rootlesskit forwards the daemon's port out of its own netns onto the shared netns's loopback only (verified, see spike result below). No TLS on loopback; Orca gets `DOCKER_HOST=tcp://127.0.0.1:2375`. `--ip 127.0.0.1` makes inner `-p 5432:5432` publish on loopback by default on the default bridge only; user-defined and compose networks ignore `--ip` and bind `0.0.0.0` (verified live), so `--default-network-opt bridge=...host_binding_ipv4=127.0.0.1` covers them too. The extra unix socket exists only so Testcontainers' Ryuk can bind-mount it inside the daemon's namespace; it is not shared with Orca.
- **Rationale**: Tailnet traffic arrives on the `tailscale0` address, not loopback, so the daemon (root-equivalent inside the sidecar) and inner ports are unreachable from the tailnet unless someone explicitly publishes to `0.0.0.0`. No shared socket volume to permission across containers.
- **Alternatives considered**: Unix socket on a shared volume (works too, adds a volume and uid/permission coupling; fall back to it if loopback binding cannot be made to work). TLS on TCP (certificate management for no gain on loopback).

**Spike result (2026-12-10, real `ts-<name>` sidecar, `docker:29-dind-rootless`, recorded against D3 above):**
- `dockerd -H tcp://127.0.0.1:2375` alone does NOT work. Rootless dockerd runs inside rootlesskit's own network namespace, so its loopback is not the shared netns: the log says "API listen on 127.0.0.1:2375" but nothing listens in the sidecar's netns and Orca cannot connect. The image's entrypoint bridges this with a rootlesskit port forward, and that forward is on `0.0.0.0`.
- Also, if the command is empty or starts with `-`, the entrypoint prepends `--host=tcp://0.0.0.0:2375` and `-p 0.0.0.0:2375:2375/tcp`, which would expose the daemon on the tailnet.
- **Working invocation:** command starting with the word `dockerd` (skips the entrypoint's default-arg block) plus environment `DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS="-p 127.0.0.1:2375:2375/tcp"` (a loopback-only rootlesskit forward) and `-H tcp://127.0.0.1:2375 --ip 127.0.0.1`. Result: `2375` listens on `127.0.0.1` only in the shared netns; `docker info` works (rootless, overlayfs); an inner `-p 5432:5432` listens on `127.0.0.1:5432` only.
- From a sibling container on the sidecar's bridge: `:2375` and the inner loopback `:5432` unreachable; a deliberate inner `-p 0.0.0.0:5433:5432` IS reachable (positive control). The tailnet-side probe was run later in the live acceptance (2026-12-10, from another tailnet peer): `:2375` and `:5432` refused, `:6768` control connected, `netstat` shows `127.0.0.1` only; persistence across a dind recreate verified (container and volume survive as a stopped container).
- Data persisted in an inner named volume across `up -d --force-recreate dind-<name>`; inner containers stop with the sidecar (no restart policy), as documented.
- Ryuk: fails with the TCP-only daemon (it bind-mounts `/var/run/docker.sock`, which does not exist in the rootless daemon's namespace). Works when the daemon also listens on `unix:///run/user/1000/docker.sock` and the client sets `TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE=/run/user/1000/docker.sock` (that socket lives in the dind container's own filesystem and is not reachable from Orca).
- Digests: `docker:29-cli@sha256:f65e9c50deb9606383e317aabf6ea5336a5e81721ff038de7ec988b998a6336c`, `docker:29-dind-rootless@sha256:d12e914c6dbd549c4aa73d88ea64636cedce7e5b1320d89021f73a1a10774745`.

### D4: Ship and require an AppArmor profile
- **Choice**: `host/apparmor/orca-fleet-dind` (grants `userns,`, `flags=(attach_disconnected,mediate_deleted,unconfined)` otherwise), installed by `scripts/setup-apparmor.sh` into `/etc/apparmor.d/` and loaded with `apparmor_parser -r` (uses sudo the same cautious way as `setup-secrets.sh`; `--dry-run` supported). `preflight.sh` fails when any instance has `docker.env` and the profile is not in `/sys/kernel/security/apparmor/profiles`. That file is root-only on typical hosts, so the fallback is a docker probe (throwaway container from the golden image under the profile; an AppArmor error fails, anything else only warns), which is why `up.sh` builds the image before preflight. The profile is `unconfined` apart from `userns,`: a prerequisite, not confinement.
- **Rationale**: Survives reboots; produces an actionable error instead of `rootlesskit ... operation not permitted`; matches how secrets setup already works.
- **Alternatives considered**: Setting the sysctl to 0 (weakens the whole host). Documenting a manual `apparmor_parser` command only (not durable, easy to forget).

### D5: Docker CLI in the golden image from a pinned `docker:<ver>-cli` image
- **Choice**: Multi-stage `COPY --from=` of the `docker` binary and the compose plugin from a pinned CLI image into the golden image; no `DOCKER_HOST` set in the image.
- **Rationale**: Docker publishes no checksum file for its static tarballs; copying from a pinned (ideally digest-pinned) official image gives a verifiable source and Dependabot coverage. The CLI is inert without a daemon, so all instances can share one image (preserves the existing "all `orca-*` use one image" check).
- **Alternatives considered**: Debian `docker.io` package (large dependency tree, daemon pieces). Per-instance image variant (breaks the single golden image invariant).

### D6: Bound the sidecar, not the inner containers
- **Choice**: `mem_limit` and `cpus` on `dind-<name>` from `docker.env` with defaults.
- **Rationale**: Inner limits are not enforced because the controllers are not delegated; the sidecar's cgroup is a hard ceiling that contains a runaway inner container.
- **Alternatives considered**: Delegating cgroup controllers (needs host/systemd configuration; deferred).

### D7: State in a per-instance named volume
- **Choice**: `<name>-docker` mounted at `/home/rootless/.local/share/docker`, added to the generated `volumes:` list.
- **Rationale**: Proven in the spike; consistent with the existing per-instance volumes; covered by the "never `down -v`" rule.

### D8: Prod is allowed but warned
- **Choice**: `gen-compose.sh` prints a warning when an instance with a tag containing `prod` enables Docker; it does not block.
- **Rationale**: The generator knows tags but not tiers; blocking on a name heuristic is wrong in both directions. The sidecar being more trusted is documented in `docs/docker.md`.
- **Alternatives considered**: Hard refusal (heuristic, surprising). Silence (the risk should be visible).

## Risks / Trade-offs

- [Sidecar is privileged and its profile is otherwise unconfined] → Opt-in per instance, off for prod by default (examples do not ship `docker.env` for prod), documented; stretch task to narrow the profile.
- [Real `ts-<name>` netns: loopback could be exposed differently than assumed] → Spike done (see D3 spike result): loopback-only listener in the shared netns, unreachable from the bridge. The probe from another tailnet node was run in the live acceptance (2026-12-10) and passed.
- [`dockerd` flag pass-through via the `docker:dind-rootless` entrypoint] → Resolved by the spike: flags alone are not enough; the command must start with `dockerd` and a loopback rootlesskit forward must be set via `DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS` (D3). The pin is digest-based, so a future image bump must re-run the exposure acceptance steps.
- [Inner memory/CPU limits silently ignored] → Documented; sidecar ceiling per D6.
- [AppArmor profile name or ABI differs on other distros] → Preflight reports a missing profile; hosts without AppArmor are an open question.
- [Rootless networking (slirp4netns/pasta) is slower and masks source IPs] → Documented trade-off; acceptable for dev databases and builds.
- [DinD restarts stop inner containers (no restart policy by default)] → Documented; users set restart policies in their own compose files.
- [Privileged sidecar bypasses `check-fleet.sh`'s "no ports/networks" assumptions] → New explicit checks (Decision D1/D3) and a check that no other service is privileged.

## Migration Plan

1. Merge; existing instances are unaffected (no `docker.env`, no new services). Rebuild the golden image to pick up the Docker CLI (inert).
2. On the host: `scripts/setup-apparmor.sh` (sudo) once.
3. Per instance: create `fleet/instances/<name>/docker.env`, run `scripts/check-fleet.sh`, then `scripts/up.sh -d`.
4. Rollback: delete `docker.env` and run `scripts/up.sh -d`; the sidecar stops being generated and `up.sh` removes the orphaned `dind-<name>` container (`scripts/remove-dind-orphans.sh`; compose does not do it by itself). The `<name>-docker` volume is kept until you delete it. The AppArmor profile can stay or be unloaded with `apparmor_parser -R`.

Acceptance: static checks pass; on a Docker-enabled dev instance `docker run hello-world`, a Postgres on `localhost`, and persistence across a sidecar recreate pass; from another tailnet node `:2375` and the inner port are unreachable.

## Open Questions

- Hosts without AppArmor or without the userns restriction: omit the `apparmor=` option (generator detects `/sys/module/apparmor/parameters/enabled`) or require the profile regardless? Owner: implementer; impact: generator and preflight only.
- Can the profile be narrowed below `flags=(unconfined)` to a mount/userns allow-list? Owner: implementer, stretch; impact: security posture, not behavior.
- Testcontainers: Ryuk starts when the client sets `TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE=/run/user/1000/docker.sock` (spike). A full Testcontainers test suite run is not done. Owner: operator; impact: docs only.
- (Resolved) Digest pins for the CLI and DinD images are recorded in D3's spike result and used in `image/Dockerfile` and `scripts/docker-compose.head.yaml`.
