## 1. Spikes (settle the open questions first)

- [x] 1.1 Against a real `ts-<name>` sidecar (not the Alpine stand-in), start a `dind-rootless` sidecar sharing its netns and confirm `dockerd -H tcp://127.0.0.1:2375 --ip 127.0.0.1` can be passed through the image entrypoint (else use `daemon.json`); record the working invocation in design.md D3
- [x] 1.2 From another container on the sidecar's bridge, confirm `:2375` and an inner `-p 5432:5432` are unreachable; fall back to the unix-socket-on-volume variant if loopback binding does not hold
- [x] 1.3 Confirm Testcontainers works with `DOCKER_HOST=tcp://127.0.0.1:2375` (Ryuk, host resolution); note the result in `docs/docker.md`
- [x] 1.4 Resolve digests for the pinned DinD and CLI images and record them

## 2. Golden image

- [x] 2.1 Add the Docker CLI and compose plugin to `image/Dockerfile` via a pinned multi-stage `COPY --from=docker:<ver>-cli`, with no `DOCKER_HOST` set
- [x] 2.2 Extend `scripts/check-image.sh` to assert the CLI and plugin exist, `DOCKER_HOST` is unset and the image still holds no secrets or state

## 3. AppArmor prerequisite

- [x] 3.1 Add `host/apparmor/orca-fleet-dind` (profile `orca-fleet-dind`, `userns,`, otherwise unconfined)
- [x] 3.2 Write `scripts/setup-apparmor.sh` (install to `/etc/apparmor.d/`, `apparmor_parser -r`, `--dry-run`, sudo only on permission errors, same style as `setup-secrets.sh`) and `scripts/check-setup-apparmor.sh`
- [x] 3.3 Add a profile-loaded check to `scripts/preflight.sh` for instances with `docker.env`, skipped when AppArmor is not enabled on the host, with a message naming `setup-apparmor.sh`
- [ ] 3.4 Stretch: try narrowing the profile below `flags=(unconfined)`; keep it only if the spike scenarios still pass

## 4. Generator

- [x] 4.1 Add a `x-dind` anchor with the pinned image to `scripts/docker-compose.head.yaml`
- [x] 4.2 In `scripts/gen-compose.sh`, emit `dind-<name>` (shared netns, `privileged`, `apparmor=orca-fleet-dind`, loopback dockerd flags, healthcheck on `docker info`, `mem_limit`/`cpus` from `docker.env`, `<name>-docker` volume) and set `DOCKER_HOST` plus `depends_on: dind-<name>` healthy on `orca-<name>`, only for instances with `docker.env`
- [x] 4.3 Validate `docker.env` keys (`DIND_MEM_LIMIT`, `DIND_CPUS` only) and warn when an instance tagged `*prod*` enables Docker
- [x] 4.4 Confirm output is byte-identical to before for a fleet with no `docker.env`

## 5. Checks

- [x] 5.1 Extend `scripts/check-fleet.sh`: for Docker instances assert shared netns, no `ports`/`networks`, healthy dependency, apparmor option, own volume, loopback flags and `DOCKER_HOST`; for all services assert no `docker.sock` bind mount and that only `dind-*` are privileged; for non-Docker instances assert no `dind-*`
- [x] 5.2 Add `scripts/check-gen-docker.sh` (generator fixtures for the scenarios in the spec: with/without `docker.env`, overrides, prod warning) and register it in `scripts/check-all.sh`
- [x] 5.3 Update `scripts/update.sh` and `scripts/check-update.sh` so the DinD image is pulled and the expected sidecar list includes `dind-<name>` for Docker instances

## 6. Docs and examples

- [x] 6.1 Write `docs/docker.md` (how to enable, host prerequisite, exposure model, resource ceiling, trade-offs, prod guidance, restart behavior)
- [x] 6.2 Update `docs/instances.md`, `docs/upgrade.md`, `docs/acceptance.md`, `README.md` and `.github/dependabot.yml`; add a commented `docker.env` example under `examples/` for the dev instance only

## 7. Acceptance (user-run)

- [x] 7.1 `scripts/setup-apparmor.sh`, then `scripts/check-all.sh` passes
- [x] 7.2 On a dev instance: `docker run hello-world`, a Postgres reachable on `localhost`, data persists across `docker compose up -d --force-recreate dind-<name>`
- [x] 7.3 From another tailnet node, the instance's `:2375` and an inner published port are unreachable
- [x] 7.4 An instance without `docker.env` is unchanged after `scripts/update.sh`
