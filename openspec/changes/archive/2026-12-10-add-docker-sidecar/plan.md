# Docker Sidecar (nested-docker) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a chosen fleet instance run Docker workloads against its own private rootless daemon without weakening the Orca container's hardening or exposing the daemon to the tailnet.

**Architecture:** `gen-compose.sh` emits an opt-in `dind-<name>` sidecar (`docker:<ver>-dind-rootless`) sharing `ts-<name>`'s network namespace, with the daemon bound to loopback. A shipped AppArmor profile (`orca-fleet-dind`) lets rootless Docker create user namespaces on hosts that restrict them; `preflight.sh` enforces it. The golden image gains an inert Docker CLI.

**Tech Stack:** bash (generator and checks), docker compose, jq, AppArmor, Debian-based golden image, `docker:*-dind-rootless` and `docker:*-cli` images.

**Spec:** `openspec/changes/add-docker-sidecar/specs/nested-docker/spec.md`, design in `design.md` (D1-D8), spike evidence in `brainstorm.md`.

## Global Constraints

- Sidecar name `dind-<name>`; volume `<name>-docker` mounted at `/home/rootless/.local/share/docker`; profile name `orca-fleet-dind`; marker file `fleet/instances/<name>/docker.env` (keys `DIND_MEM_LIMIT` default `4g`, `DIND_CPUS` default `2`; nothing else allowed).
- Daemon: `-H tcp://127.0.0.1:2375` and `--ip 127.0.0.1`; Orca gets `DOCKER_HOST=tcp://127.0.0.1:2375`. No TLS.
- `dind-<name>`: `network_mode: service:ts-<name>`, no `ports`, no `networks`, `privileged: true`, `security_opt: ["apparmor=orca-fleet-dind"]`, `depends_on: ts-<name>` healthy. `orca-<name>` depends on `dind-<name>` healthy.
- Never mount `docker.sock` from the host. `dind-*` are the only privileged services. `orca-*` keep `cap_drop: [ALL]`, `no-new-privileges`, uid 1000.
- Output for a fleet with no `docker.env` is byte-identical to today's. All `orca-*` use one image.
- Never run `docker compose down -v`. Tests must not touch the live fleet (project `orca-fleet`); use throwaway project names and `$TMPDIR`-style scratch dirs.
- Pin images by tag (digest where resolvable); Dependabot must cover them.
- Per user rules: run the build/type check and the relevant test suite (`scripts/check-all.sh`) after each task, and before committing check subagent output for destructive operations and registrations (new checks added to `check-all.sh`).

## Review Focus

- `docker.env` present but empty, or containing an unknown key or a bad value (`DIND_CPUS=abc`): generation fails with a message naming the file and key, never emits a half-valid sidecar.
- Fleet with a mix of Docker and non-Docker instances: only the enabled ones get `dind-*`, `<name>-docker`, `DOCKER_HOST`; names with hyphens (`work-dev-1`) work in every generated identifier.
- Host without AppArmor, or profile unloaded: `up.sh`/preflight message is actionable and does not trigger on fleets with no `docker.env`.
- Tailscale sidecar restart: `dind-<name>` and `orca-<name>` must be restarted with it (stale netns); docs and `update.sh` recreate all three.
- Instance tagged `prod` enabling Docker: warning on stderr, generation still exits 0.

---

## Task 1: Spikes against a real `ts-<name>` sidecar

**Files:**
- Create (scratch, not committed): `$SCRATCH/dind-spike2/compose.yaml`
- Modify: `openspec/changes/add-docker-sidecar/design.md` (D3, Open Questions), `tasks.md` (tick 1.1-1.4)

**Interfaces:**
- Produces: the exact `dockerd` invocation that works through the `docker:dind-rootless` entrypoint (flags or `daemon.json`), the verified loopback/tailnet exposure result, and image digests, all recorded in design.md. Tasks 4-5 consume these values.

- [ ] **Step 1:** Create a scratch compose project (name `dindspike2`) using the real pinned `tailscale/tailscale` image with a throwaway reusable auth key supplied by the user (or `TS_USERSPACE=false` with no auth if the user declines; then test exposure from another container on the bridge only), the proposed `dind-` service, and a client with orca's hardening.
- [ ] **Step 2:** Start it with the AppArmor profile loaded (`sudo apparmor_parser -r` run by the user). Run: `docker compose -p dindspike2 exec -T client docker info`. Expected: prints server info, `rootless` in security options.
- [ ] **Step 3:** Verify flag pass-through: `docker compose -p dindspike2 exec -T client sh -c 'nc -z 127.0.0.1 2375 && echo listening'` and, from `docker run --rm --network <sidecar bridge> alpine nc -zv -w2 <ts-ip> 2375`. Expected: listening on loopback, connection refused/timeout from the bridge. If the entrypoint rejects the flags, switch to a read-only `daemon.json` mount and record that.
- [ ] **Step 4:** Run an inner `docker run -d -p 5432:5432 postgres:18`. Expected: reachable at `localhost:5432` from the client; unreachable from the bridge.
- [ ] **Step 5:** Run a minimal Testcontainers-style check (any project with Ryuk, or `docker run -v /var/run/docker.sock` style access via `DOCKER_HOST`). Record result.
- [ ] **Step 6:** Resolve digests (`docker buildx imagetools inspect docker:<ver>-dind-rootless`, same for `-cli`); record in design.md. Tear down with `docker compose -p dindspike2 down -v` (scratch project only). Commit design/tasks updates.

## Task 2: Docker CLI in the golden image

**Files:**
- Modify: `image/Dockerfile`, `scripts/check-image.sh`
- Test: `scripts/check-image.sh`

**Interfaces:**
- Produces: image with `/usr/local/bin/docker` and the compose plugin at `/usr/local/lib/docker/cli-plugins/docker-compose`, `DOCKER_HOST` unset.

- [ ] **Step 1:** In `check-image.sh`, add assertions: `docker --version` and `docker compose version` succeed in the image; `printenv DOCKER_HOST` is empty. Run `scripts/check-image.sh orca-fleet/golden:latest`. Expected: FAIL on the new assertions.
- [ ] **Step 2:** Add `ARG DOCKER_CLI_IMAGE=docker:<ver>-cli@sha256:<digest from Task 1>` and `COPY --from=${DOCKER_CLI_IMAGE}` of the docker binary and compose plugin (copy only those files). Do not add `DOCKER_HOST` or any daemon.
- [ ] **Step 3:** Build via `scripts/ensure-image.sh` (or `docker build -t orca-fleet/golden:latest image/`) and rerun `check-image.sh` and `check-volumes.sh`. Expected: PASS, including the existing no-secrets assertions.
- [ ] **Step 4:** Commit `feat: add docker CLI to golden image`.

## Task 3: AppArmor profile, installer, preflight

**Files:**
- Create: `host/apparmor/orca-fleet-dind`, `scripts/setup-apparmor.sh`, `scripts/check-setup-apparmor.sh`
- Modify: `scripts/preflight.sh`, `scripts/check-all.sh`

**Interfaces:**
- Produces: `fleet_preflight` additionally fails with a message containing `scripts/setup-apparmor.sh` when any instance has `docker.env`, AppArmor is enabled (`/sys/module/apparmor/parameters/enabled` is `Y`) and `orca-fleet-dind` is absent from `/sys/kernel/security/apparmor/profiles`. Env override `APPARMOR_PROFILES_FILE` and `APPARMOR_ENABLED_FILE` point those two paths at fixtures for tests.

- [ ] **Step 1:** Write `check-setup-apparmor.sh` first: `setup-apparmor.sh --dry-run` prints the install and load steps and changes nothing (compare `/etc/apparmor.d/orca-fleet-dind` mtime/absence before and after); preflight fixture cases: no `docker.env` passes with the profile absent; `docker.env` + AppArmor enabled + profile absent fails with the message; profile present passes; AppArmor disabled passes. Register it in `check-all.sh`. Run it. Expected: FAIL (script missing).
- [ ] **Step 2:** Create `host/apparmor/orca-fleet-dind` with the profile from `brainstorm.md` renamed to `orca-fleet-dind`.
- [ ] **Step 3:** Implement `scripts/setup-apparmor.sh [--dry-run]` modelled on `setup-secrets.sh`: copy to `/etc/apparmor.d/orca-fleet-dind` mode 644 root-owned, `apparmor_parser -r`, sudo only on permission errors (`sudo -n` without a tty), never run when the fleet has no Docker instance unless `--force`; exit with a clear message if `apparmor_parser` is missing.
- [ ] **Step 4:** Add the profile check to `scripts/preflight.sh` per the Interfaces block.
- [ ] **Step 5:** Run `scripts/check-setup-apparmor.sh` and `scripts/check-all.sh`. Expected: PASS. Commit `feat: apparmor profile and installer for the docker sidecar`.

## Task 4: Generator support

**Files:**
- Modify: `scripts/docker-compose.head.yaml`, `scripts/gen-compose.sh`
- Create: `scripts/check-gen-docker.sh`
- Modify: `scripts/check-all.sh`

**Interfaces:**
- Consumes: Task 1's exact dockerd invocation and image digest; Task 3's profile name.
- Produces: for an instance `n` with `fleet/instances/n/docker.env`: services `dind-n` and `orca-n` env `DOCKER_HOST`, volume `n-docker`; stderr warning containing `prod` and the instance name when its tag contains `prod`.

- [ ] **Step 1:** Write `check-gen-docker.sh` with fixture fleets in a temp dir. Cases (test names): `no_docker_env_is_byte_identical` (compare against output generated from the same fixture at the parent commit's generator, stored as a golden file), `empty_docker_env_gets_defaults` (mem `4g`, cpus `2`), `override_mem_limit` (`DIND_MEM_LIMIT=8g`), `unknown_key_rejected`, `bad_cpus_rejected`, `mixed_fleet_only_enabled_instance_has_dind`, `hyphenated_name`, `prod_tag_warns_but_succeeds`. Register in `check-all.sh`. Run. Expected: FAIL.
- [ ] **Step 2:** Add an `x-dind` anchor to `docker-compose.head.yaml` (pinned image, `restart: unless-stopped`, `privileged: true`, `security_opt`, healthcheck `docker info` against `127.0.0.1:2375`).
- [ ] **Step 3:** In `gen-compose.sh`, read `docker.env` with a strict parser (only `KEY=value` lines, allowed keys, value regexes for sizes `^[0-9]+[kmg]?$` and cpus `^[0-9]+(\.[0-9]+)?$`), emit the `dind-<name>` block, the `orca-<name>` additions and the volume, and the prod warning. Leave all other output untouched.
- [ ] **Step 4:** Run `scripts/check-gen-docker.sh` and `scripts/check-all.sh`; also `docker compose --project-directory . config --no-env-resolution` on a Docker-enabled fixture. Expected: PASS. Commit `feat: generate opt-in docker sidecar`.

## Task 5: check-fleet, update and image-pull wiring

**Files:**
- Modify: `scripts/check-fleet.sh`, `scripts/update.sh`, `scripts/check-update.sh`, `.github/dependabot.yml`

**Interfaces:**
- Consumes: Task 4's generated shape.

- [ ] **Step 1:** Extend `check-fleet.sh` per the spec scenarios: for instances with `docker.env` assert shared netns, no `ports`/`networks`, `depends_on` healthy for both sidecars, `apparmor=orca-fleet-dind`, own `<name>-docker` volume, loopback flags, `DOCKER_HOST`; for all services no bind source containing `docker.sock` and `privileged` only on `dind-*`; for instances without `docker.env` no `dind-*`. Add mutation tests alongside the existing ones (copy the compose, break one property, expect FAIL) in `check-gen-docker.sh` or the existing check-fleet tests.
- [ ] **Step 2:** Update `update.sh` to pull the DinD image and recreate `dind-<name>` before `orca-<name>`, and `check-update.sh` so its expected sidecar list derives `dind-<name>` from the fleet (same derivation style as the `ts-` names). Add the image to Dependabot.
- [ ] **Step 3:** Run `scripts/check-all.sh`. Expected: PASS. Commit `feat: check and update the docker sidecar`.

## Task 6: Docs and examples

**Files:**
- Create: `docs/docker.md`, `examples/instances/work-dev-1/docker.env` (commented defaults, dev only)
- Modify: `docs/instances.md`, `docs/upgrade.md`, `docs/acceptance.md`, `README.md`

- [ ] **Step 1:** Write `docs/docker.md`: enabling, `setup-apparmor.sh`, exposure model (loopback only; explicit `0.0.0.0` publishes reach the tailnet), resource ceiling and that inner limits are not enforced, state volume and "never `down -v`", restart behavior and the stale-netns rule, prod guidance, Testcontainers notes from Task 1.
- [ ] **Step 2:** Add the Docker acceptance steps (spec scenarios) to `docs/acceptance.md`; link the new doc from README and instances.md; add the `docker.env` example (check `init-fleet.sh` copies it and `check-init-fleet.sh` still passes).
- [ ] **Step 3:** Run `scripts/check-all.sh`. Expected: PASS. Commit `docs: docker sidecar`.

## Task 7: User-run acceptance

- [ ] **Step 1:** User runs `scripts/setup-apparmor.sh`, enables `docker.env` on a dev instance, `scripts/check-all.sh`, `scripts/up.sh -d`.
- [ ] **Step 2:** `docker run hello-world`; Postgres on `localhost`; recreate the sidecar and confirm data persists.
- [ ] **Step 3:** From another tailnet node confirm `:2375` and the inner port are unreachable; confirm a non-Docker instance is unchanged after `scripts/update.sh`. Tick 7.x in `tasks.md`.
