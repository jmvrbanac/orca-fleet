# Dev Image and Per-Instance Image Selection Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let an instance choose its image with `fleet/instances/<name>/image`, and ship a published dev image with Go, Rust, pyenv (+ latest Python) and npm.

**Architecture:** `gen-compose.sh` validates the optional file and writes an `image:` override on that instance's `orca-<name>` service only. `ensure-image.sh` learns the set of images in use (`--print-images`) and obtains each; `update.sh` checks each before recreating. `image/Dockerfile.dev` builds `FROM` the base, is labelled `org.orca-fleet.variant=dev`, and `publish-image` builds/checks/publishes it per architecture after the base.

**Tech Stack:** bash (offline check scripts with fake `docker`), Docker/compose, GitHub Actions, Debian stable-slim, Go tarball, rustup, pyenv.

**Spec:** `openspec/changes/add-dev-image/` (`design.md`, `specs/instance-image-selection/spec.md`, `specs/dev-image/spec.md`, `tasks.md`).

## Global Constraints

- Fleets without an `image` file MUST generate byte-identical compose output (`scripts/testdata/gen-compose-no-docker.golden.yaml`).
- `image` file value matches `^[A-Za-z0-9][A-Za-z0-9._/:@-]*$`; blank lines and `#` comments ignored; exactly one value; must be a regular file (directory or dangling symlink rejected); error names the file and leaves the output untouched.
- Override only on `orca-<name>`; never on `ts-<name>` or `dind-<name>`.
- Local tags: base `orca-fleet/golden:latest`, dev `orca-fleet/dev:latest`. GHCR: `ghcr.io/jmvrbanac/orca-fleet` (base), `ghcr.io/jmvrbanac/orca-fleet-dev` (dev).
- Dev image: `ARG BASE=orca-fleet/golden:latest`; label `org.orca-fleet.variant=dev`; tools in `/usr/local` and `/opt` (never `/home/orca`); `/opt/pyenv` and `/opt/rustup` owned by `orca`; `CARGO_HOME`, `GOPATH`, npm global prefix under `/home/orca`; every version an `ARG`; Go and rustup-init verified against published sha256, build fails on mismatch.
- `ORCA_IMAGE`, `Dockerfile.custom`, step labels of `update.sh` keep their meaning.
- Never `docker compose down -v`. Offline checks must not start containers.
- Commit messages end with the attribution line from the session's system-reminder.

## Review Focus

- Image file with trailing whitespace/CRLF or a `#` comment line: accepted after trimming; a value with spaces is rejected.
- Two instances naming the same dev image: pulled/built/checked once (`--print-images` is distinct).
- Fleet dir missing or `fleet/` absent (CI, `ensure-image.sh` called by `up.sh` before init): `--print-images` prints only the default image, exit 0.
- `ORCA_IMAGE` set to a custom image and an instance naming `orca-fleet/dev:latest`: both obtained; instances without the file still use `ORCA_IMAGE`.
- Empty `/home/orca` volume mounted over the dev image: tools still run, `cargo`/`go`/`npm -g` write to the volume.

---

## File Structure

- Modify `scripts/gen-compose.sh` (validate + emit), `scripts/check-fleet.sh` (image assertion), `scripts/ensure-image.sh` (`--print-images`, dev image), `scripts/update.sh` (loop checks), `scripts/check-image.sh` (dev checks), `scripts/check-all.sh` (register new test), `scripts/check-ensure-image.sh`, `scripts/check-update.sh`.
- Create `scripts/check-gen-image.sh` (modelled on `scripts/check-gen-bashrc.sh`), `image/Dockerfile.dev`.
- Modify `.github/workflows/publish-image.yml`, `.github/workflows/checks.yml`, `docs/instances.md`, `docs/upgrade.md`, `README.md`.

## Task 1: `image` file in gen-compose

**Files:**
- Modify: `scripts/gen-compose.sh` (per-instance validation loop near the `bashrc_extra` check; `orca-$n` heredoc)
- Create: `scripts/check-gen-image.sh`
- Modify: `scripts/check-all.sh` (add `run "check-gen-image.sh" ...` next to `check-gen-bashrc.sh`)

**Interfaces:**
- Produces: associative array `iref[$n]` in gen-compose (set only when the file is valid); output line `    image: <ref>` directly after `    <<: *orca` in `orca-<n>`.

- [ ] **Step 1: Write `scripts/check-gen-image.sh`** copying the `mkfleet`/`run_gen`/`svc`/`chk` helpers from `check-gen-bashrc.sh`. Cases, each a `chk`: `no_image_is_byte_identical` (golden compare via `sed "s#$f#@FLEET@#g"`); `image_override_exact` (`    image: orca-fleet/dev:latest` appears exactly once, inside `orca-alpha`, right after `<<: *orca`; absent from `ts-*`, `orca-beta-2`); `comments_blank_and_crlf_accepted`; `empty_rejected`, `two_values_rejected`, `space_in_value_rejected`, `bad_start_char_rejected` (each: exit non-zero, stderr contains `instances/alpha/image`, output file byte-unchanged via sentinel as in `directory_rejected`); `directory_rejected` and `dangling_symlink_rejected` (stderr contains `instances/alpha/image must be a regular file`); `docker_and_image_same_instance` (override only on `orca-alpha`, `dind-alpha` has no `image:` other than the anchor's); `valid_yaml` via `docker compose config --no-env-resolution` when docker is present.
- [ ] **Step 2: Run** `bash scripts/check-gen-image.sh` — Expected: FAIL (overrides not generated; validation cases fail).
- [ ] **Step 3: Implement** in `gen-compose.sh`: in the per-instance loop, if `$fleet/instances/$n/image` exists or is a symlink, require `-f` (message `gen-compose: instances/$n/image must be a regular file`), read it with `tr -d '\r'`, drop blank and `#` lines, require exactly one remaining line, trim, match the Global-Constraints regex; on any failure print `gen-compose: instances/$n/image: <reason>` and `exit 1` before the output is written; store in `iref[$n]`. In the `orca-$n` block emit the `image:` line conditionally (a separate `[ -n "${iref[$n]:-}" ] && cat >>"$tmp" <<EOT` after `<<: *orca`) so no-file output is unchanged.
- [ ] **Step 4: Run** `bash scripts/check-gen-image.sh` and `bash scripts/check-gen-bashrc.sh` and `bash scripts/check-gen-docker.sh` — Expected: all print `OK` (golden still byte-identical).
- [ ] **Step 5: Register** `check-gen-image.sh` in `scripts/check-all.sh`; run `bash scripts/check-all.sh` — Expected: new line `PASS check-gen-image.sh`.
- [ ] **Step 6: Commit** `feat: per-instance image file in gen-compose`.

## Task 2: check-fleet accepts per-instance images

**Files:**
- Modify: `scripts/check-fleet.sh:37-38` (replaces "all orca-* services share one image")
- Test: extend `scripts/check-gen-image.sh` with the `check_fleet_*` mutation pattern from `check-gen-bashrc.sh` (reuse its `cf`, `mutate`, `inblk` helpers)

**Interfaces:**
- Consumes: Task 1 output.
- Produces: `check-fleet.sh` fails with `orca-<n> image <got> does not match instances/<n>/image (<want>)` or, with no file, `orca-<n> image <got> is not the default image (<want>)`.

- [ ] **Step 1: Add tests** `check_fleet_image_fleet_passes` (fleet with one `image` file passes) and mutations `image_wrong_on_instance` (change `orca-alpha`'s image line), `image_on_instance_without_file` (give `orca-beta-2` the dev image); expect the messages above.
- [ ] **Step 2: Run** `bash scripts/check-gen-image.sh` — Expected: FAIL (old assertion rejects differing images; new messages absent).
- [ ] **Step 3: Implement** in `check-fleet.sh`: compute the default image as `${ORCA_IMAGE:-orca-fleet/golden:latest}`; for each `orca-*` service compare its resolved `.image` with `instances/<n>/image`'s value (same parsing as gen-compose, via a shared tiny sourced helper `scripts/image-ref.sh` exposing `read_image_ref <file>` that prints the value or returns non-zero; gen-compose also sources it) or with the default.
- [ ] **Step 4: Run** `bash scripts/check-gen-image.sh`, `bash scripts/check-gen-bashrc.sh` and `bash scripts/check-all.sh` — Expected: OK.
- [ ] **Step 5: Commit** `feat: check-fleet understands per-instance images`.

## Task 3: ensure-image provisions every image in use

**Files:**
- Modify: `scripts/ensure-image.sh`
- Test: `scripts/check-ensure-image.sh` (fake `docker` already logs `build`/`pull`/`tag`/`image inspect`)

**Interfaces:**
- Consumes: `scripts/image-ref.sh` (`read_image_ref`) from Task 2; `scripts/fleet-dir.sh` `resolve_fleet_dir` (sets `$FLEET`).
- Produces: `ensure-image.sh --print-images` prints one image per line (default image first, then distinct instance images, sorted); default and `--rebuild` runs ensure all of them.

- [ ] **Step 1: Add fake-docker tests**: `print-images: no fleet prints default only` (exit 0); `print-images: lists dev once for two instances`; `dev via ghcr pulls orca-fleet-dev and tags orca-fleet/dev:latest`; `dev via local builds -f image/Dockerfile.dev --build-arg BASE=orca-fleet/golden:latest -t orca-fleet/dev:latest`; `no instance image: dev never pulled`; `unknown image missing: exit 1 with hint`; `ORCA_IMAGE custom + dev: both ensured`.
- [ ] **Step 2: Run** `bash scripts/check-ensure-image.sh` — Expected: FAIL on the new cases.
- [ ] **Step 3: Implement** a `fleet_images` function (tolerates a missing fleet: if `resolve_fleet_dir` fails, return the default only), `--print-images`, and a loop that ensures each image: base as today; `orca-fleet/dev:latest` via ghcr pull+tag (`ghcr.io/jmvrbanac/orca-fleet-dev:latest`) or local build per `ORCA_IMAGE_SOURCE`; custom via `Dockerfile.custom` as today; anything else must satisfy `have`, else exit 1 with a hint naming `docs/upgrade.md`. Keep `--print-image` (singular) unchanged.
- [ ] **Step 4: Run** `bash scripts/check-ensure-image.sh` — Expected: `check-ensure-image: OK`.
- [ ] **Step 5: Commit** `feat: ensure-image provisions every image in use`.

## Task 4: update.sh checks every image

**Files:**
- Modify: `scripts/update.sh` (the two check steps), `scripts/check-update.sh`

**Interfaces:**
- Consumes: `ensure-image.sh --print-images`.

- [ ] **Step 1: Update `check-update.sh`** so the order test still holds with unchanged step labels and add `check steps loop over --print-images` (grep the dry-run output for `--print-images`).
- [ ] **Step 2: Run** `bash scripts/check-update.sh` — Expected: FAIL on the new assertion.
- [ ] **Step 3: Implement**: keep labels `check image has no baked-in secrets or state` and `check image volumes and mountpoints`; each runs a small `bash -c 'for i in $(scripts/ensure-image.sh --print-images); do scripts/check-image.sh "$i" || exit 1; done'` (and `check-volumes.sh`); dry-run prints `<resolved images>`.
- [ ] **Step 4: Run** `bash scripts/check-update.sh` and `bash scripts/update.sh --dry-run --no-pull` — Expected: OK and eight steps listed in order.
- [ ] **Step 5: Commit** `feat: update.sh checks every image in use`.

## Task 5: `image/Dockerfile.dev`

**Files:**
- Create: `image/Dockerfile.dev`

**Interfaces:**
- Produces: image with label `org.orca-fleet.variant=dev`; env `RUSTUP_HOME=/opt/rustup`, `PYENV_ROOT=/opt/pyenv`, `CARGO_HOME=/home/orca/.cargo`, `GOPATH=/home/orca/go`, `NPM_CONFIG_PREFIX=/home/orca/.npm-global`; `PATH` includes `/usr/local/go/bin`, `/opt/pyenv/shims`, `/opt/pyenv/bin`, `/home/orca/.cargo/bin`, `/home/orca/.npm-global/bin`.

- [ ] **Step 1: Resolve versions** at implementation time and record as `ARG`s: `GO_VERSION` (latest stable from go.dev/dl JSON, with per-arch `GO_SHA256_AMD64`/`GO_SHA256_ARM64`), `RUST_TOOLCHAIN=stable` pinned to a dated or numbered release, `RUSTUP_INIT_VERSION` (+ per-arch sha256 from `static.rust-lang.org/rustup/archive/<ver>/<triple>/rustup-init.sha256`), `PYENV_GIT_TAG` (release tag; not `PYENV_VERSION`, which pyenv reads as the Python version), `PYTHON_VERSION` (latest stable CPython).
- [ ] **Step 2: Write the Dockerfile** `ARG BASE=orca-fleet/golden:latest` / `FROM ${BASE}` / `USER root`; one `apt-get` layer for `build-essential`, pyenv's documented build dependencies (libssl, zlib, bz2, readline, sqlite, ncurses, xz, libffi, tk, lzma dev headers), `nodejs`, `npm`; Go tarball verified with `sha256sum --check` (arch via `TARGETARCH`, as the base Dockerfile does); rustup-init verified, run with `RUSTUP_HOME=/opt/rustup CARGO_HOME=/opt/cargo --no-modify-path --profile minimal -c clippy -c rustfmt --default-toolchain $RUST_TOOLCHAIN`, then the `rustup` binary copied to `/usr/local/bin` with symlinks for `cargo rustc rustdoc rustfmt cargo-clippy clippy-driver`, and `/opt/cargo` removed; pyenv `git clone --depth 1 --branch $PYENV_GIT_TAG` into `/opt/pyenv`, `pyenv install $PYTHON_VERSION && pyenv global $PYTHON_VERSION`; `chown -R orca:orca /opt/pyenv /opt/rustup`; `ENV`s from Interfaces; `LABEL org.orca-fleet.variant=dev`; `USER orca`.
- [ ] **Step 3: Build** for the host arch: `docker build -f image/Dockerfile.dev --build-arg BASE=orca-fleet/golden:latest -t orca-fleet/dev:latest image` — Expected: succeeds (long: compiles CPython).
- [ ] **Step 4: Prove the checksum guard**: rebuild with a deliberately wrong `--build-arg GO_SHA256_<ARCH>=0...0` — Expected: build fails at the Go layer.
- [ ] **Step 5: Smoke**: `docker run --rm --entrypoint sh orca-fleet/dev:latest -c 'go version; rustc --version; cargo --version; cargo clippy --version; rustfmt --version; pyenv --version; python --version; pyenv global; npm --version'` — Expected: all print; `python` matches `PYTHON_VERSION`. Then with an empty volume: `docker run --rm -v tmpvol:/home/orca --entrypoint sh orca-fleet/dev:latest -c 'go version && cargo --version && npm config get prefix'` — Expected: still works. Then as `orca`: `pyenv install --list | head -1` and `rustup toolchain list` — Expected: no permission errors.
- [ ] **Step 6: Commit** `feat: dev image with Go, Rust, pyenv and npm`.

## Task 6: dev checks in check-image.sh

**Files:**
- Modify: `scripts/check-image.sh` (new numbered section before the final PASS)

**Interfaces:**
- Consumes: label from Task 5.

- [ ] **Step 1: Add the check**: a new section reading `docker image inspect --format '{{ index .Config.Labels "org.orca-fleet.variant" }}' "$img"`; when `dev`, `bad` for each of `go version`, `rustc --version`, `cargo --version`, `pyenv --version`, `python --version` (output must contain the pyenv global from `pyenv global`), `npm --version` failing under `run`.
- [ ] **Step 2: Run** `scripts/check-image.sh orca-fleet/dev:latest` — Expected: `PASS: orca-fleet/dev:latest`; `scripts/check-image.sh orca-fleet/golden:latest` still PASS with no dev section run.
- [ ] **Step 3: Prove it can fail**: `docker run` a throwaway tag made with `docker build` of `FROM orca-fleet/dev:latest` + `RUN rm /usr/local/bin/cargo` and the same label — Expected: FAIL naming `cargo`.
- [ ] **Step 4: Run** `scripts/check-volumes.sh orca-fleet/dev:latest` — Expected: PASS.
- [ ] **Step 5: Commit** `feat: check-image verifies the dev tools`.

## Task 7: publish and CI

**Files:**
- Modify: `.github/workflows/publish-image.yml`, `.github/workflows/checks.yml`

- [ ] **Step 1: publish-image**: add job `build-dev` (`needs: build`, same arch/runner matrix, `permissions: packages: read`) that logs in to GHCR, pulls `ghcr.io/<repo>:sha-<short>-<arch>`, tags it `orca-fleet/golden:latest`, builds `image/Dockerfile.dev` with `--build-arg BASE=orca-fleet/golden:latest`, runs `check-image.sh` and `check-volumes.sh` on `orca-fleet/dev:latest`, labels `org.opencontainers.image.source`, and pushes `ghcr.io/<repo>-dev:sha-<short>-<arch>`. Change `publish` to `needs: [build, build-dev]` and run its tag loop for both repositories. `paths:` already covers `image/**`.
- [ ] **Step 2: checks.yml**: after "Check image" add steps building and checking the dev image (`docker build -f image/Dockerfile.dev ...`, `check-image.sh orca-fleet/dev:latest`), same `if: steps.changed.outputs.run == '1'` guard.
- [ ] **Step 3: Verify offline**: `python3 -c "import yaml,sys; [yaml.safe_load(open(f)) for f in sys.argv[1:]]" .github/workflows/*.yml` — Expected: no error; `bash scripts/check-all.sh` — Expected: OK.
- [ ] **Step 4: Commit** `ci: build, check and publish the dev image`. Confirmation of the real run happens after push (Task 8).

## Task 8: docs and final verification

**Files:**
- Modify: `docs/instances.md` (new section "Choosing an image per instance (`image`)": file format, `orca-fleet/dev:latest`, activation via `scripts/update.sh`, rollback by deleting the file, do not use on prod), `docs/upgrade.md` (dev image, `Dockerfile.dev` ARGs and how to bump, tools in `/opt` reset on image update), `README.md` (one paragraph under Updating)

- [ ] **Step 1: Write the docs** as above; note home-volume locations (`~/.cargo`, `~/go`, `~/.npm-global`).
- [ ] **Step 2: Full verification**: `bash scripts/check-all.sh` — Expected: `RESULT: OK`; `openspec validate add-dev-image` — Expected: valid; regenerate compose for the existing fleet and compare with git's last output — Expected: no diff when no `image` file.
- [ ] **Step 3: End-to-end on this host** (with the user's OK, since it recreates containers): add `image` to one non-prod instance, `scripts/update.sh`, then `docker compose exec orca-<n> go version`.
- [ ] **Step 4: Commit, push, confirm** `gh run list` shows `publish-image` and `checks` green and both tags published.
