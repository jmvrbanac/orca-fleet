## Context

All `orca-<name>` services are generated from one anchor in `scripts/docker-compose.head.yaml` with `image: ${ORCA_IMAGE:-orca-fleet/golden:latest}`. `ensure-image.sh` provisions one base image (pulled from `ghcr.io/jmvrbanac/orca-fleet:latest` by default, built locally with `ORCA_IMAGE_SOURCE=local`) plus an optional `Dockerfile.custom` layer for `ORCA_IMAGE`. `update.sh` rebuilds that image, runs `check-image.sh` and `check-volumes.sh` on it, then recreates containers. `check-fleet.sh` asserts all `orca-*` services use the same image. Per-instance state follows the pattern of optional files (`bashrc_extra`, `docker.env`) under `fleet/instances/<name>/`, validated strictly by `gen-compose.sh`. `/home/orca` is a per-instance volume, so anything installed there hides image content.

## Goals / Non-Goals

**Goals:**
- Dev tools (Go, Rust, pyenv + latest Python, npm) available on chosen instances only.
- Existing fleets, prod and the generated compose file are unchanged unless an `image` file is added.
- Reproducible, pinned, multi-arch published dev image, checked like the base.

**Non-Goals:**
- No per-instance Dockerfiles or arbitrary image building; `Dockerfile.custom` and `ORCA_IMAGE` keep their meaning.
- No hardening changes for prod beyond not shipping the tools there.
- No other languages, no tool version managers beyond pyenv, no automatic version bumps.

## Decisions

### D1: Per-instance `image` file
- **Choice**: `fleet/instances/<name>/image` holds one image reference. Blank lines and `#` comments are ignored; exactly one other line is required, matching `^[A-Za-z0-9][A-Za-z0-9._/:@-]*$`. A directory, symlink-to-nowhere, empty file or bad value makes `gen-compose.sh` fail naming the file. (Implementer's call: exact error wording, mirroring `bashrc_extra`.)
- **Rationale**: Same operator pattern as `bashrc_extra`; absent file keeps today's behavior.
- **Alternatives considered**: a global switch (all-or-nothing, rejected by the user); a keyword like `dev` (hides which image runs; a plain name is explicit).

### D2: Generated compose override
- **Choice**: `gen-compose.sh` writes `image: <name>` directly under `<<: *orca` for that instance's `orca-<name>` only. Sidecars (`ts-`, `dind-`) are untouched. Fleets without the file produce byte-identical output (the existing golden file).
- **Rationale**: An explicit key after a YAML merge key overrides the anchor's value; no change to the anchor.
- **Alternatives considered**: per-instance env var interpolation (`${ORCA_IMAGE_<NAME>}`; needs `.env` plumbing and breaks the one-file-per-instance model).

### D3: Image set and provisioning
- **Choice**: `ensure-image.sh` gains `--print-images`, listing the default image (as today) plus every distinct image named in an instance `image` file. It ensures each: the base and the dev image (local tag `orca-fleet/dev:latest`) via pull-or-build, the custom image via `Dockerfile.custom` as today; any other name must already exist locally or the script fails with a hint. Pull is `ghcr.io/jmvrbanac/orca-fleet-dev:latest`; `ORCA_IMAGE_SOURCE=local` builds `image/Dockerfile.dev` with `--build-arg BASE=orca-fleet/golden:latest`. The fleet dir is found as `update.sh` does (`fleet-dir.sh`).
- **Rationale**: Keeps one script that knows how to obtain images; only images actually used get pulled, so a prod-only host never downloads the dev image.
- **Alternatives considered**: always pulling both images (wasteful, surprising on prod hosts).

### D4: `update.sh` and checks
- **Choice**: The "rebuild image" step calls `ensure-image.sh --rebuild` which covers every image; the two check steps loop over `--print-images`. Step labels stay unchanged so `check-update.sh` keeps its order test, updated only where the commands differ. `check-fleet.sh` replaces "all orca-* share one image" with "each `orca-<name>` image equals its `image` file, else the default image". `check-all.sh` runs the image checks on the default image as today.
- **Rationale**: Minimal movement of tested behavior.

### D5: `image/Dockerfile.dev`
- **Choice**: `ARG BASE=orca-fleet/golden:latest`, `FROM ${BASE}`, `USER root`, install, `USER orca`; label `org.orca-fleet.variant=dev`. Versions are `ARG`s: Go (latest stable at implementation time; per-arch tarball verified against go.dev's published sha256), rustup + stable toolchain with clippy and rustfmt (rustup-init verified against its published sha256), pyenv pinned to a release tag with its build dependencies and the latest stable CPython installed and set global, Debian `nodejs` and `npm`.
- **System-wide locations**: Go in `/usr/local/go`; rustup toolchains in `RUSTUP_HOME=/opt/rustup` with the proxy binaries linked into `/usr/local/bin`; pyenv in `PYENV_ROOT=/opt/pyenv`. `/opt/rustup` and `/opt/pyenv` are owned by `orca` so the agent can `rustup toolchain install` and `pyenv install`; those additions live in the container layer and reset on image update, which is accepted. `CARGO_HOME`, `GOPATH` and the npm global prefix point into `/home/orca` (volume, writable, persistent) via `ENV`.
- **Rationale**: Nothing the agent needs is hidden by the home volume; no image state lives in the volume.
- **Alternatives considered**: apt Rust/Go (old versions); installing under `/home/orca` (hidden by the volume); preinstalling several Pythons (size).

### D6: Dev-image checks
- **Choice**: `check-image.sh` reads the `org.orca-fleet.variant` label; on `dev` it additionally requires `go version`, `rustc --version`, `cargo --version`, `pyenv --version`, `python --version` (resolving to the pyenv global), and `npm --version` to run, and keeps all secret/state scans. The base image's checks are unchanged.
- **Alternatives considered**: detecting by presence of `/opt/pyenv` (fragile); a separate script (duplicated scans).

### D7: Publishing
- **Choice**: `publish-image` keeps its per-architecture build jobs and adds, after the base is pushed per-arch, a native-runner job per architecture that builds the dev image `FROM` that per-arch base tag, runs `check-image.sh` and `check-volumes.sh` on it, and pushes a per-arch dev tag; the final job merges multi-arch `latest`, date and `sha` tags for `ghcr.io/jmvrbanac/orca-fleet-dev` as it does for the base. `checks.yml` image-checks also build and check the dev image when `image/` changes.
- **Rationale**: The dev image is always built from the exact base it ships with, on native hardware (no emulation of the Rust/Python builds).

## Risks / Trade-offs

- [Image size and build time (pyenv compiling Python, rustup)] → the dev image is opt-in per instance; weekly rebuild already exists.
- [Base and dev `latest` pulled at slightly different times] → `update.sh` pulls both in one run; the dev image tag is rebuilt on every base publish.
- [Tools added by the agent into `/opt/pyenv` / `/opt/rustup` are lost on image update] → accepted; documented. Projects needing persistence use the home volume.
- [Dev image carries compilers on an instance that holds credentials] → the operator opts in per instance; docs say not to put it on prod instances.
- [Go/Rust/pyenv checksums or tags go stale] → versions are pinned `ARG`s bumped by hand; the build fails on a checksum mismatch rather than silently trusting a download.

## Migration Plan

Merge, then wait for `publish-image` to publish both tags. Existing fleets need no change. To use the dev image: create `fleet/instances/<name>/image` containing `orca-fleet/dev:latest`, run `scripts/update.sh`. Rollback: delete the `image` file and run `scripts/update.sh`; the instance returns to the base image with its volumes intact.

## Open Questions

None blocking. Exact versions (Go, Rust channel date, CPython, pyenv tag, Debian Node) are resolved at implementation time and recorded in the Dockerfile.
