# Instance Secrets Directory Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give each instance an optional read-only directory for secret files.

**Architecture:** `gen-compose.sh` mounts `<secrets root>/<name>/secrets` when it exists. Preflight, setup and fleet checks treat it as they treat `ssh/`.

**Tech Stack:** Bash, Docker Compose, jq; offline tests in `scripts/check-*.sh`.

**Spec:** `openspec/changes/add-instance-secrets-dir/specs/instance-secrets-dir/spec.md` (design: `../../design.md`)

## Global Constraints

- Mount target `/home/orca/.secrets`, read-only, `orca-<name>` only.
- Emitted source: `${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/<name>/secrets`.
- Host lookup order: `FLEET_SECRETS_DIR`, `ORCA_FLEET_SECRETS`, `/etc/orca-fleet`.
- Directory 700, files 600, every entry owned by `FLEET_UID` (default 1000).
- Without the directory, `compose.yaml` is byte-identical to today's.
- No image changes. `ssh/` and `tokens.env` behaviour unchanged.
- Tests never touch `/etc`: they set `FLEET_SECRETS_DIR` to a temp directory.

## Review Focus

- Root given only as `ORCA_FLEET_SECRETS`: the mount still appears (Task 1).
- Empty `secrets/` directory: mounted (Task 1).
- Instance with `docker.env`: `dind-<name>` never gets the mount (Task 1).
- Loose file in a subdirectory of `secrets/`: preflight fails (Task 2).
- `secrets/` symlinked to a directory: setup refuses and leaves the target alone (Task 2).

---

## Task 1: Optional mount in the generator

**Files:**
- Create: `scripts/check-gen-secrets.sh` (follow `scripts/check-gen-bashrc.sh`)
- Modify: `scripts/gen-compose.sh`, `scripts/check-all.sh`

**Interfaces:**
- Produces: the line `      - ${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/<name>/secrets:/home/orca/.secrets:ro`, after the `.ssh` line.

- [ ] **Step 1:** Write `check-gen-secrets.sh` using `mkfleet`/`svc` as in the bashrc test, with `FLEET_SECRETS_DIR="$tmp/sec"`. Cases:
  - `absent_is_byte_identical`: equals `testdata/gen-compose-no-docker.golden.yaml` after the `@FLEET@` substitution
  - `present_only_on_that_orca`: `secrets` appears once in `orca-alpha`, nowhere else (empty directory)
  - `orca_fleet_secrets_fallback`: same result with only `ORCA_FLEET_SECRETS` set
  - `docker_env_instance`: `dind-alpha` has no `.secrets`
  - `symlink_rejected`, `file_rejected`: non-zero exit, stderr contains `alpha/secrets must be a real directory`, output file untouched
- [ ] **Step 2:** Add `run "check-gen-secrets.sh" ...` to `check-all.sh`. Run `scripts/check-gen-secrets.sh`; expect FAIL on the presence cases.
- [ ] **Step 3:** In `gen-compose.sh`, set `sroot="${FLEET_SECRETS_DIR:-${ORCA_FLEET_SECRETS:-/etc/orca-fleet}}"`, reject a non-directory or symlink in the validation loop, and emit the line when `[ -d "$sroot/$n/secrets" ]`.
- [ ] **Step 4:** Run `scripts/check-gen-secrets.sh`, `check-gen-bashrc.sh`, `check-gen-docker.sh`, `check-gen-image.sh`; all OK.
- [ ] **Step 5:** Commit `feat: mount optional per-instance secrets directory`.

## Task 2: Preflight and setup

**Files:**
- Modify: `scripts/preflight.sh`, `scripts/check-preflight.sh`, `scripts/setup-secrets.sh`, `scripts/check-setup-secrets.sh`

**Interfaces:**
- Produces: `_fleet_private_dir <dir>` (returns 1 and prints `PREFLIGHT FAIL: ...` naming the path) in `preflight.sh`; `ensure_private_dir <dir>` in `setup-secrets.sh`, renamed from `ensure_ssh`.

- [ ] **Step 1:** Add preflight cases with `FLEET_UID="$(id -u)"` and otherwise valid secrets: no `secrets/` passes; directory 755, file 644, `sub/file` 644, symlink, and regular file each fail naming the path; wrong owner (`FLEET_UID=4242`) fails.
- [ ] **Step 2:** Add setup cases: `secrets/` created at 700 for `a` and `b-prod`; a 644 file becomes 600 with content unchanged; second run prints no `create:` or `fixed:`; a symlinked `secrets` is refused and the target's mode is unchanged.
- [ ] **Step 3:** Run both tests; expect FAIL on the new cases.
- [ ] **Step 4:** Move the `ssh` owner and mode checks into `_fleet_private_dir` and call it for `ssh` (required) and `secrets` (only if `-e` or `-L`). In setup, call `ensure_private_dir` for both.
- [ ] **Step 5:** Run both tests; all OK. Commit `feat: check and create the secrets directory`.

## Task 3: Fleet check guard

**Files:**
- Modify: `scripts/check-fleet.sh`, `scripts/check-gen-secrets.sh`, `scripts/check-all.sh`

**Interfaces:**
- Consumes: the mount line from Task 1.
- Produces: failure text `<service> /home/orca/.secrets must be mounted read-only exactly once from <name>/secrets (and only when that directory exists)`.

- [ ] **Step 1:** Add `check_fleet_*` cases using the `mutate` pattern from the bashrc test: unmodified passes; writable mount, wrong instance source, missing mount, mount without a directory, and mount on `ts-alpha` each fail.
- [ ] **Step 2:** Run; expect FAIL (check-fleet passes the mutations).
- [ ] **Step 3:** In `check-fleet.sh`, add the guard beside the `bashrc_extra` one, and reject the target on any non-`orca-` service.
- [ ] **Step 4:** In `check-all.sh`, give one fixture instance a `secrets/` directory (700) holding a 600 file.
- [ ] **Step 5:** Run `scripts/check-all.sh`; expect `RESULT: OK`. Commit `feat: require the secrets mount to be read-only`.

## Task 4: Documentation

**Files:**
- Modify: `docs/host-secrets.md`

- [ ] **Step 1:** Add `secrets/` to the layout tree and modes; say it is optional, read-only at `/home/orca/.secrets`, readable by every process in the instance.
- [ ] **Step 2:** Add the kubeconfig example: file at `<root>/<name>/secrets/kubeconfig` (owner 1000, mode 600), `KUBECONFIG=/home/orca/.secrets/kubeconfig` in `tokens.env`, then `scripts/up.sh -d`. Note that the image has no `kubectl`.
- [ ] **Step 3:** Say to run `scripts/up.sh -d` after adding or removing the directory, and add a prod checklist item: `secrets/` holds only narrow, revocable deploy credentials.
- [ ] **Step 4:** Run `scripts/check-all.sh`; expect `RESULT: OK`. Commit `docs: per-instance secrets directory`.

## After the tasks (user-run)

On a live instance: `cat` a file in `/home/orca/.secrets` succeeds; `touch /home/orca/.secrets/x` fails.
