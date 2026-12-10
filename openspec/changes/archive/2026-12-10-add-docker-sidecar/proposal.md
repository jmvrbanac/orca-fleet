## Why

Projects an Orca instance works on often need Docker (image builds, `docker compose`, Testcontainers, dev databases), but the instance containers have no container runtime and cannot get one safely: they run as uid 1000 with all capabilities dropped. Mounting the host Docker socket would give every instance root on the host and undo the per-instance isolation. A spike showed a rootless Docker-in-Docker sidecar works, with a host AppArmor profile and loopback-only exposure.

## What Changes

- Add an opt-in per-instance Docker capability: a rootless DinD sidecar `dind-<name>` that shares the instance's Tailscale network namespace, so `localhost` ports of inner containers work from the Orca container.
- Enable it per instance with a non-secret `fleet/instances/<name>/docker.env` file; instances without it are generated exactly as today.
- Keep the daemon API and inner published ports on loopback only, so they are never reachable over the tailnet.
- Ship an AppArmor profile that allows user namespaces (needed on hosts with `kernel.apparmor_restrict_unprivileged_userns=1`), a script to install it, and a preflight check in `up.sh`.
- Add the Docker CLI and compose plugin to the golden image (inert without `DOCKER_HOST`).
- Bound the sidecar's memory and CPU as a whole and persist inner state in a per-instance volume.
- Extend `check-fleet.sh`, `update.sh` and the docs to cover the sidecar.

**Orca container hardening**
- From: no Docker available to the workload
- To: unchanged hardening (`cap_drop: ALL`, `no-new-privileges`, uid 1000), plus a Docker CLI and `DOCKER_HOST` pointing at the sidecar when enabled
- Reason: keep the agent container as locked down as today; the privileged part lives in a separate sidecar
- Impact: non-breaking; instances without `docker.env` are unchanged

## Capabilities

### New Capabilities
- `nested-docker`: opt-in rootless Docker daemon per instance, its network exposure limits, host prerequisites (AppArmor profile), state persistence and resource bounds

### Modified Capabilities

None. `openspec/specs/` is empty because `multiple-orca-instances` is not archived yet, so the related `fleet-instances` and `tailnet-isolation` requirements cannot be delta-modified here; their interaction is stated in the new spec's requirements instead.

## Impact

- `scripts/gen-compose.sh` (emits `dind-<name>`, volumes, `DOCKER_HOST`), `scripts/docker-compose.head.yaml` (new anchor, pinned image)
- `scripts/preflight.sh`, `scripts/up.sh`, `scripts/check-fleet.sh`, `scripts/check-all.sh`, `scripts/update.sh`, `scripts/check-update.sh`, `scripts/check-image.sh`
- `image/Dockerfile` (Docker CLI + compose plugin); new `host/apparmor/` profile and `scripts/setup-apparmor.sh`
- `docs/` (new `docker.md`, updates to `instances.md`, `upgrade.md`, `acceptance.md`, README), `.github/dependabot.yml` (the pinned DinD image)
- Host: one AppArmor profile loaded with sudo; needs a kernel with unprivileged user namespaces. No change to the tailnet ACL schema, but inner ports must be considered when writing it.
