# add-bashrc-extra Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An operator can drop `fleet/instances/<name>/bashrc_extra` to customise interactive bash shells in that instance, opt-in, read-only, with no change for fleets that don't use it.

**Architecture:** The image appends a hook to `/etc/bash.bashrc` (root-owned, not shadowed by the `/home/orca` volume) that sources `/etc/orca/bashrc_extra` when readable. `scripts/gen-compose.sh` mounts the instance's file there read-only, only when it is a regular file. `check-fleet.sh` and `check-image.sh` guard the mount and the hook.

**Tech Stack:** bash scripts, `docker compose config --format json` + jq, Dockerfile (debian:stable-slim), existing offline check scripts wired in `scripts/check-all.sh`.

**Spec:** `openspec/changes/add-bashrc-extra/specs/instance-shell-customization/spec.md`, `design.md` and `tasks.md` in the same directory.

## Global Constraints

- Mount target exactly `/etc/orca/bashrc_extra`, read-only (`:ro`), on `orca-<name>` only; source is `$ref/instances/<name>/bashrc_extra`.
- Hook goes in `/etc/bash.bashrc`, NOT `~/.bashrc` (the home volume shadows image files). The image MUST NOT contain `/etc/orca/bashrc_extra`.
- Fleets without any `bashrc_extra` MUST generate byte-identical output: `scripts/testdata/gen-compose-no-docker.golden.yaml` must pass unmodified.
- Only emit the mount when the source is a regular file; if it exists (or is a dangling symlink) but is not a regular file, `gen-compose.sh` MUST fail naming the instance and path. (Docker would otherwise create a directory at the source.)
- Scope A: interactive shells only. Do NOT add `BASH_ENV`, other dotfiles, a `bashrc.d/` directory, or an `examples/` copy of the file.
- Build/test hygiene: do NOT retag `orca-fleet/golden:latest` (live containers use it) and do NOT run `docker compose up/exec` against the live project. Test the image under a throwaway tag.
- Commit trailer on every commit: `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.
- `scripts/check-all.sh` must stay green (11 checks today, 12 after Task 2), also with `FLEET_DIR=$PWD/fleet`.

## Review Focus

- `bashrc_extra` exists but is empty (0 bytes): mount still emitted, shell starts, no output.
- `bashrc_extra` is a directory or a dangling symlink: generator fails clearly; nothing generated.
- Only one of several instances has the file: only that instance's `orca-*` gets the mount; others' blocks are byte-identical to before.
- The file contains a failing command or a syntax error: an interactive shell still starts and runs later commands.
- `check-fleet.sh` line 159 rejects unexpected files under `instances/`; a fleet that uses `bashrc_extra` must not trip it.
- File is not readable by uid 1000 on the host: the hook silently skips it; docs must say the file needs to be world/uid-1000 readable.

---

## Task 1: Image hook and image check

**Files:**
- Modify: `image/Dockerfile` (a `RUN` as root, before `USER orca`)
- Modify: `scripts/check-image.sh` (new numbered scan before the final `PASS`)

**Interfaces:**
- Produces: `/etc/bash.bashrc` ends with a block that sources `/etc/orca/bashrc_extra` if readable; the image has no `/etc/orca/bashrc_extra`.

- [ ] **Step 1: Write the failing checks in `scripts/check-image.sh` (new scan 7)**
  Using the existing `run` / `scan` helpers and a direct `docker run` for the mount cases:
  - `scan 'grep -q "/etc/orca/bashrc_extra" /etc/bash.bashrc && echo OK'` must print `OK`; else `bad "bash.bashrc does not source /etc/orca/bashrc_extra"`.
  - `scan '[ ! -e /etc/orca/bashrc_extra ] || echo BAD'` must be empty; else `bad "image ships /etc/orca/bashrc_extra"`.
  - Functional, with a temp file `f` containing `alias zz_probe=true`: `docker run --rm -v "$f:/etc/orca/bashrc_extra:ro" --entrypoint bash "$img" -ic 'alias zz_probe'` stdout contains `zz_probe`; the same with `bash -c 'alias zz_probe'` (non-interactive) must NOT contain it.
  - Failure isolation: file containing `false` then a syntax error line (`if then`): `bash -ic 'echo still-here'` stdout contains `still-here` and exits 0. Ignore stderr (job-control noise is expected without a tty).
  - No file mounted: `bash -ic 'echo ok'` stdout is exactly `ok`.
  Name each failure message after the spec scenario it pins.

- [ ] **Step 2: Run against the current image to see it fail**
  Build nothing yet. Run: `scripts/check-image.sh orca-fleet/golden:latest`
  Expected: FAIL lines for the hook and the alias scenario (the old image has no hook). This is read-only against the image.

- [ ] **Step 3: Implement the hook in `image/Dockerfile`**
  One `RUN` before `USER orca` appending (via `printf ... >> /etc/bash.bashrc`) exactly:
  ```
  # Per-instance shell customisation: fleet/instances/<name>/bashrc_extra, mounted read-only.
  if [ -r /etc/orca/bashrc_extra ]; then . /etc/orca/bashrc_extra; fi
  ```
  Use the `if` form (not `&&`) so sourcing `/etc/bash.bashrc` returns 0 when the file is absent. Add a comment line in the Dockerfile naming the spec. Do not create `/etc/orca`.

- [ ] **Step 4: Build under a throwaway tag and run the checks**
  Run: `docker build -t orca-fleet/golden:bashrc-test image/ && scripts/check-image.sh orca-fleet/golden:bashrc-test`
  Expected: `PASS: orca-fleet/golden:bashrc-test`. Then `docker rmi orca-fleet/golden:bashrc-test`. Never touch the `latest` tag.

- [ ] **Step 5: Commit**
  `git add image/Dockerfile scripts/check-image.sh && git commit -m "feat: source an optional per-instance bashrc_extra from /etc/bash.bashrc"`

---

## Task 2: Generator mount and generator test

**Files:**
- Modify: `scripts/gen-compose.sh` (orca-`$n` volumes heredoc, around the `CLAUDE.md` mount line)
- Create: `scripts/check-gen-bashrc.sh` (executable)
- Modify: `scripts/check-all.sh` (add `run "check-gen-bashrc.sh" ...` after `check-gen-docker.sh`)

**Interfaces:**
- Consumes: instance directory layout `fleet/instances/<n>/{CLAUDE.md,tailscale.env,[bashrc_extra]}`; the `$ref` path variable already in `gen-compose.sh`.
- Produces: in `orca-<n>` volumes, the line `      - $ref/instances/<n>/bashrc_extra:/etc/orca/bashrc_extra:ro` immediately after the `CLAUDE.md` mount line, only when the file is a regular file. Error text for the bad case: `gen-compose: instances/<n>/bashrc_extra must be a regular file` (exit 1, nothing written).

- [ ] **Step 1: Write `scripts/check-gen-bashrc.sh` (failing)**
  Model it on `scripts/check-gen-docker.sh`: same `mkfleet`, `run_gen`, `svc`, `chk` helpers (copy the few lines, do not source that script) and golden path. Cases, each a `chk` named after its scenario:
  - `no_bashrc_is_byte_identical`: std fleet (`alpha`, `beta-2`, `gamma`) with no file; `sed "s#$f#@FLEET@#g" out | cmp -s - golden`.
  - `with_bashrc_exact_mount`: file on `alpha` only; `svc orca-alpha` contains exactly the mount line above, exactly once; `svc orca-beta-2` and all `ts-*` blocks contain no `bashrc_extra`; blocks of other instances equal their no-file output.
  - `empty_file_still_mounted`: 0-byte file → mount present.
  - `directory_rejected`: `mkdir instances/alpha/bashrc_extra` → generator exits non-zero, stderr contains `instances/alpha/bashrc_extra must be a regular file`, no output file.
  - `dangling_symlink_rejected`: `ln -s /nonexistent instances/alpha/bashrc_extra` → same error.
  - `valid_yaml`: when `docker` exists, `docker compose --project-directory ... config -q` accepts the output with the mount (use the same technique as `check-gen-docker.sh`; it never starts anything).
  Print `check-gen-bashrc: OK` on success, exit `$fail`.

- [ ] **Step 2: Wire into `scripts/check-all.sh` and run to see RED**
  Add the `run` line. Run `scripts/check-gen-bashrc.sh`. Expected: FAIL on `with_bashrc_exact_mount`, `empty_file_still_mounted`, `directory_rejected`, `dangling_symlink_rejected` (generator ignores the file today); `no_bashrc_is_byte_identical` already passes.

- [ ] **Step 3: Implement in `scripts/gen-compose.sh`**
  Per instance, before emitting orca's volumes: if `[ -e "$fleet/instances/$n/bashrc_extra" ] || [ -L ... ]` then require `[ -f ... ]` (follows symlinks) else print the error above and `exit 1` before writing anything (validate in the early per-instance loop next to the CLAUDE.md/tailscale.env check, which already runs before output is produced). When it is a regular file, append the mount line after the `CLAUDE.md` line. Split the existing volumes heredoc so the trailing blank line (service terminator) is still emitted last and unconditionally; byte-identical output without the file is the acceptance test.

- [ ] **Step 4: Run tests**
  `scripts/check-gen-bashrc.sh`, then `scripts/check-gen-docker.sh` (golden must still pass untouched), then `scripts/check-all.sh`.
  Expected: all OK (12 checks).

- [ ] **Step 5: Commit**
  `git add scripts/gen-compose.sh scripts/check-gen-bashrc.sh scripts/check-all.sh && git commit -m "feat: generator mounts an optional per-instance bashrc_extra read-only"`

---

## Task 3: check-fleet guards

**Files:**
- Modify: `scripts/check-fleet.sh` (allowlist at the "unexpected files under instances/" line; new per-instance assertions near the CLAUDE.md `:ro` check)
- Modify: `scripts/check-gen-bashrc.sh` (mutation tests; reuse the mutation pattern from `scripts/check-gen-docker.sh` around its `check_fleet_mutation`/`mutate`/`inblk`/`ins` helpers)

**Interfaces:**
- Consumes: Task 2's generated mount line and `check-gen-bashrc.sh` fixtures.
- Produces: `check-fleet.sh` failure messages (exact strings the tests grep for):
  - `<svc> mounts /etc/orca/bashrc_extra but is not an orca-* service`
  - `<svc> /etc/orca/bashrc_extra not mounted :ro`
  - `<svc> /etc/orca/bashrc_extra must be mounted exactly once from instances/<n>/bashrc_extra`

- [ ] **Step 1: Write failing mutation tests in `scripts/check-gen-bashrc.sh`**
  With a fleet where `alpha` has the file, generate `base`, then mutate and expect `check-fleet` to fail with the exact message:
  - `bashrc_writable`: drop `:ro` from the mount line → `orca-alpha /etc/orca/bashrc_extra not mounted :ro`.
  - `bashrc_on_ts`: insert the same mount into `ts-alpha` → message naming `ts-alpha`.
  - `bashrc_on_dind` is covered by the same rule (a `dind-*` service must also fail) if a docker fixture is cheap; otherwise skip and say so.
  - `bashrc_twice`: duplicate the line → exactly-once message.
  - `bashrc_wrong_source`: point the source at `instances/beta-2/bashrc_extra` → exactly-once-from-own-file message.
  - Also a positive case: `check-fleet` passes on the unmutated fixture fleet with the file (this exercises the allowlist).
  Mutation helpers must fail loudly when a mutation changes nothing (as in `check-gen-docker.sh`).

- [ ] **Step 2: Run to see RED**
  `scripts/check-gen-bashrc.sh` → the positive case fails on `unexpected files under instances/` and the mutation cases fail (`check-fleet passed`).

- [ ] **Step 3: Implement in `scripts/check-fleet.sh`**
  (a) add `! -name bashrc_extra` to the `find "$FLEET/instances" -type f ...` allowlist. (b) For every service (including sidecars), using `q`/`qb`/`bad` helpers on the resolved config: any volume with `.target=="/etc/orca/bashrc_extra"` on a non-`orca-*` service fails; for each `orca-<n>`, count of that target must be 0, or exactly 1 with `read_only==true` and `.source` ending in `/instances/<n>/bashrc_extra`; and it must be 1 iff the instance's file exists in `$FLEET`. Keep the existing `all binds :ro` check as is.

- [ ] **Step 4: Run tests**
  `scripts/check-gen-bashrc.sh`, `scripts/check-gen-docker.sh`, `scripts/check-fleet.sh` (real fleet via `FLEET_DIR=$PWD/fleet`), `scripts/check-all.sh`. Expected: all OK.

- [ ] **Step 5: Commit**
  `git add scripts/check-fleet.sh scripts/check-gen-bashrc.sh && git commit -m "feat: check-fleet guards the bashrc_extra mount"`

---

## Task 4: Docs

**Files:**
- Modify: `docs/instances.md` (new section "Shell customisation (`bashrc_extra`)")
- Modify: `docs/acceptance.md` (new live steps)
- Modify: `README.md` (one pointer line in the docs list near the `docs/docker.md` line)

**Interfaces:**
- Consumes: behaviour from Tasks 1-3 (paths, scope, error text).

- [ ] **Step 1: Write the docs section**
  In `docs/instances.md`: where the file goes (`fleet/instances/<name>/bashrc_extra`, git-ignored), a three-line example (an alias, a `PATH` addition, a `PS1` tweak), and the limits stated plainly: interactive shells only (terminals, `docker compose exec orca-<n> bash`; not `bash -c` or scripts the agent spawns); runs in the agent's shell so no secrets (put environment variables the agent needs in `tokens.env`); the file must be readable by uid 1000 (default mode 0644; a 0600 file owned by another user is silently skipped); recreate after editing (`docker compose up -d --force-recreate orca-<name>`) because editors that replace the file leave the old inode mounted; needs the image rebuilt once (`scripts/update.sh` or `scripts/ensure-image.sh --rebuild`); rollback is deleting the file and `scripts/up.sh -d`.
- [ ] **Step 2: Write acceptance steps in `docs/acceptance.md`** (user-run, new numbered section): rebuild, add file with an alias, `up.sh -d`, `docker compose exec orca-<n> bash -ic 'alias'` shows it, `bash -c 'alias'` does not, `docker compose exec orca-<n> sh -c 'echo x >> /etc/orca/bashrc_extra'` fails read-only, an Orca terminal opened from the UI shows/doesn't show it (record which), and an instance without the file is unchanged after `scripts/update.sh`.
- [ ] **Step 3: README pointer**, then `scripts/check-all.sh` (docs have link/consistency checks in `check-prod-instructions.sh`/others; must stay green).
- [ ] **Step 4: Commit**
  `git add docs README.md && git commit -m "docs: bashrc_extra shell customisation"`

---

## Task 5: Live acceptance (user-run, controller-assisted)

**Files:** none (results recorded in `openspec/changes/add-bashrc-extra/tasks.md` and, for the open design question, `design.md`).

- [ ] **Step 1:** Rebuild the real image tag (`scripts/ensure-image.sh --rebuild`) and add a `bashrc_extra` to one dev instance. This recreates that instance's `orca-*` container: ask the user first.
- [ ] **Step 2:** Run the `docs/acceptance.md` steps from Task 4; record whether Orca's own terminals and Claude's spawned shells load the file (design open question) in `design.md`.
- [ ] **Step 3:** Run `scripts/update.sh --no-pull` and confirm an instance without the file has an identical resolved config before and after (snapshot with `docker compose config --format json | jq -S` as done for the Docker change).
- [ ] **Step 4:** Tick `5.1`/`5.2` in `tasks.md`.
