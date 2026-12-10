# Nested Docker (opt-in sidecar)

An instance can have its own Docker daemon, so the agent can run `docker run`, `docker compose`
and database containers for tests. It is off by default and enabled per instance.

## Enable it

1. Create `fleet/instances/<name>/docker.env`. An empty file means defaults. The example fleet ships
   `examples/instances/work-dev-1/docker.env.example` (all commented); `init-fleet.sh` copies it as
   `docker.env.example`, which is inactive. Copy or rename it to `docker.env` to turn Docker on.
2. Once per host, run `scripts/setup-apparmor.sh` (uses sudo for the root-only steps; `--dry-run`
   shows the steps, `--force` installs even if no instance has `docker.env`). It installs
   `host/apparmor/orca-fleet-dind` to `/etc/apparmor.d/` and loads it.
3. `scripts/up.sh -d`.

`docker.env` accepts only two keys (no secrets, never sourced as shell):

| Key | Default | Notes |
|-----|---------|-------|
| `DIND_MEM_LIMIT` | `4g` | unit `k`, `m` or `g` required, non-zero |
| `DIND_CPUS` | `2` | non-zero |

The preflight (run by `up.sh` and `check-fleet.sh`) refuses to start when an instance has
`docker.env`, AppArmor is enabled and the profile `orca-fleet-dind` is not loaded. On a typical host
the non-root user cannot read `/sys/kernel/security/apparmor/profiles`, so the preflight instead
probes through the docker daemon by starting a throwaway container from the golden image under the
profile. The probe needs that image to exist locally, so `up.sh` builds the image (`ensure-image.sh`)
before running the preflight; only if the result is still inconclusive does the preflight warn and
continue. Only a probe error that mentions AppArmor counts as "profile not loaded".

## What you get

For each instance with `docker.env` the generator adds `dind-<name>` (docker `dind-rootless`, image
pinned by digest), a volume `<name>-docker`, and sets `DOCKER_HOST=tcp://127.0.0.1:2375` for
`orca-<name>`, which waits for the daemon to be healthy. `dind-<name>` shares the instance's
Tailscale network namespace (`network_mode: service:ts-<name>`) and has no `ports:` or `networks:`.
Instances without `docker.env` are generated exactly as before. The golden image contains only the
Docker CLI and compose plugin; it does not set `DOCKER_HOST`.

## Exposure model

- Rootless `dockerd` runs inside rootlesskit's own network namespace, so `-H tcp://127.0.0.1:2375`
  on its own listens on rootlesskit's loopback, not on the instance's shared namespace, and
  `orca-<name>` cannot connect. The sidecar sets
  `DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS="-p 127.0.0.1:2375:2375/tcp"`, a rootlesskit port forward that
  puts `:2375` on loopback of the shared namespace (and nowhere else).
- Result: the daemon (no TLS) listens on `127.0.0.1:2375` only in the instance's network namespace.
  Verified in the spike from a sibling container on the sidecar's bridge network: `:2375` is not
  reachable from there. Tailnet traffic arrives on the `tailscale0` address, not loopback, so it
  cannot reach a loopback-only listener; probed from another tailnet node, see Status below.
- Inner published ports bind to loopback by default on BOTH kinds of network. `--ip 127.0.0.1` only
  affects the default bridge; containers on user-defined networks (including every `docker compose`
  project network) ignore it and bind `0.0.0.0`. The sidecar therefore also sets
  `--default-network-opt bridge=com.docker.network.bridge.host_binding_ipv4=127.0.0.1`. Verified on a
  rootless dind: ports published from the default bridge, a user-defined network and a compose
  network all show `127.0.0.1` in `netstat`. The agent reaches them at `localhost:<port>`.
- An explicit `-p 0.0.0.0:5433:5432` inside publishes on all of the instance's addresses: in the
  spike it WAS reachable from the sibling container on the bridge, and expect it to reach the
  instance's tailnet address too (not probed from the tailnet). The only gate is your ACL, so do
  that deliberately.
- The command must start with the word `dockerd`. With an empty command, or one starting with `-`,
  the image's entrypoint adds a TCP listener and a rootlesskit port forward for `:2375` on all
  interfaces, which would put the daemon on the tailnet.
- The daemon also listens on the unix socket `/run/user/1000/docker.sock` (for Testcontainers'
  Ryuk, below). That socket is in `dind-<name>`'s own filesystem and is not shared with
  `orca-<name>`.
- No host `docker.sock` is mounted into any service.

## Resource ceiling

`DIND_MEM_LIMIT` and `DIND_CPUS` cap the sidecar as a whole (everything running inside it). Limits
on inner containers (`--memory`, `--cpus`) are not enforced, because the memory controller is not
delegated to the rootless daemon.

## State and data safety

Images, containers and volumes of the inner daemon live in the volume `<name>-docker`. It survives
recreating the sidecar and is not shared between instances. **Never run `docker compose down -v`**:
it deletes this volume along with every other instance volume.

Rollback: delete `fleet/instances/<name>/docker.env` and run `scripts/up.sh -d`. `DOCKER_HOST` goes
away and the sidecar stops being generated. `docker compose up` itself never removes the now-orphaned
`dind-<name>` container, so `up.sh` (and therefore `update.sh`) runs `scripts/remove-dind-orphans.sh`
first, which removes any `dind-*` container of this checkout whose service is no longer generated
(nothing else is touched). Check with `docker ps`: no `dind-<name>`. The `<name>-docker` volume is
KEPT, with all inner images and data; delete it by hand (`docker volume rm`) if you want it gone.

## Restarts and the stale network namespace rule

`dind-<name>` and `orca-<name>` share the namespace of `ts-<name>`. If `ts-<name>` is restarted or
recreated, recreate `dind-<name>` and `orca-<name>` too, otherwise they keep a dead namespace.
`scripts/update.sh` recreates everything (`up --force-recreate`), so it is safe. By hand:

```
docker compose up -d --force-recreate ts-<name> dind-<name> orca-<name>
```

Inner containers stop whenever the sidecar stops and have no restart policy unless you set one
(for example `docker run --restart unless-stopped`).

## Trade-offs and security

- `dind-<name>` is `privileged: true` and is the most trusted component of the fleet. Its AppArmor
  profile is otherwise unconfined and only grants `userns,`. `orca-<name>` keeps `cap_drop: [ALL]`,
  `no-new-privileges` and uid 1000, and the sidecar is the only privileged service.
- It is opt-in per instance and off by default.
- Do not enable it on prod instances. The generator prints a warning to stderr when the instance's
  tag contains `prod`, and still generates.

## Testcontainers

`DOCKER_HOST=tcp://127.0.0.1:2375` is set for the orca container, which is what Testcontainers reads.

The Ryuk reaper bind-mounts the daemon's socket into its own container. With the default
(`/var/run/docker.sock`) that fails, because the socket does not exist in the rootless daemon's
namespace. Verified to work: set, in the test environment inside `orca-<name>`,

```
TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE=/run/user/1000/docker.sock
```

which is the daemon's socket inside `dind-<name>`. The alternative is
`TESTCONTAINERS_RYUK_DISABLED=true` (no reaper: leftover test containers are not cleaned up
automatically; not exercised in the spike).

## Hosts without AppArmor

The preflight skips the profile check when AppArmor is not enabled on the host, but the generator
always emits `security_opt: ["apparmor=orca-fleet-dind"]`. What Docker does with that profile name
on a host without AppArmor is an open question and has not been tested here; if the sidecar fails to
start on such a host, report it.

## Status / verification

Static checks (`scripts/check-all.sh`) verify the generated configuration, including that the
daemon is configured for loopback only (command, `-H` values, `--ip`, `--default-network-opt`, and the rootlesskit forward).

A spike against a real `ts-<name>` sidecar (`docker:29-dind-rootless`) verified:

- `:2375` and an inner `-p 5432:5432` listen on `127.0.0.1` only in the shared namespace;
  `docker info` works from the instance (rootless, overlayfs).
- Neither is reachable from a sibling container on the sidecar's bridge network; a deliberate inner
  `-p 0.0.0.0:...` is (positive control).
- Data in an inner named volume survives `up -d --force-recreate dind-<name>`.
- Ryuk works with `TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE` as described above.

Live run (2026-12-10), from another tailnet peer: `:2375` and an inner `:5432` were refused, the
control port `:6768` connected, and `netstat` inside the instance showed only `127.0.0.1` listeners.
Persistence across a `dind-<name>` recreate was verified; the inner container and its volume survive
as a stopped container. Re-run the exposure steps in
[acceptance.md](acceptance.md#65-nested-docker-sidecar) after any change to the sidecar.

## Known limitations

- Image bumps: the loopback guarantee depends on the `docker:<n>-dind-rootless` entrypoint's behaviour
  (see the command and rootlesskit notes above). Any bump of that image, including a Dependabot PR,
  must re-run acceptance 6.5 step 5 before merging.
- AppArmor 3.x hosts: `host/apparmor/orca-fleet-dind` declares `abi <abi/4.0>`. Hosts with AppArmor 3.x
  need that line adjusted (or removed) before `setup-apparmor.sh` can load it.
- `scripts/preflight.sh <name>` with explicit instance arguments skips the AppArmor check (it has no
  fleet to look up `docker.env` in). `up.sh`, which runs it with no arguments, is unaffected.
- The profile is `flags=(unconfined)` plus `userns,`: it is a prerequisite for rootless dockerd, not a
  confinement layer. `dind-<name>` is privileged.
