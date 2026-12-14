<!-- Raw capture of the verbal brainstorm (no docs/superpowers/specs written, per CLAUDE.md). -->

# Brainstorm: Go / Rust / pyenv / npm on the fleet boxes

## Background
- Request: "set up Go, Rust, PyEnv, and NPM on these boxes". Earlier in the same session `gh` and `neovim` were added to the base image.
- Concern raised while scoping: the base image is published to GHCR and used by every instance, prod included. pyenv needs a C toolchain and dev headers (~400 MB), so putting everything in the base means every instance, including prod, gets compilers.

## Q1: where do the tools live?
Options offered: (a) base image for all instances, (b) separate dev image, (c) git-ignored `Dockerfile.custom` only.
**Decision: (b) a separate dev image**, so prod stays lean and keeps no compilers.

## Finding that follows from Q1
The image is global today: every `orca-<name>` service uses `${ORCA_IMAGE:-orca-fleet/golden:latest}` (scripts/docker-compose.head.yaml). `check-fleet.sh` asserts all `orca-*` services share one image. So a dev image needs per-instance image selection, which is a new capability (hence OpenSpec).

## Q2: how does an instance choose its image?
Options: optional per-instance file vs one global switch.
**Decision: optional `fleet/instances/<name>/image` file** (same pattern as `bashrc_extra` / `docker.env`). Absent = base image, so existing fleets and prod are unchanged by default.

## Playback agreed
- `gen-compose.sh` writes an `image:` override on that instance's `orca-<name>` service only; validated; empty or malformed file is an error.
- `ensure-image.sh` / `update.sh` make sure base plus every image named in an `image` file exist (GHCR pull by default, `ORCA_IMAGE_SOURCE=local` builds), and run the image checks on each before recreating containers.
- `image/Dockerfile.dev` is built FROM the base and published by `publish-image` (amd64 + arm64) as `ghcr.io/jmvrbanac/orca-fleet-dev`.
- `ORCA_IMAGE` and `Dockerfile.custom` keep their meaning.

## Q3: what to install, and what defaults?
User answer to "what do you build" was "the dev image" (restating the plan), so defaults were proposed and left correctable:
- Go: latest stable, checksum-verified, `/usr/local/go`.
- Rust: rustup, system-wide `RUSTUP_HOME`, stable toolchain + clippy + rustfmt; `CARGO_HOME` in the home volume (writable cache).
- pyenv: `/opt/pyenv` with build dependencies.
- npm: Debian `nodejs` / `npm`.
- All versions pinned as `ARG`s and bumped by hand (like ORCA_VERSION / CLAUDE_VERSION).
**User correction: pyenv should come with the latest stable Python installed and set as the global default.**

## Acceptance criteria stated
1. Instance with an `image` file runs the dev image; without it runs the base.
2. `update.sh` handles both images and checks them before recreating containers.
3. `check-image.sh` passes on the dev image, and `go`, `rustc`, `pyenv`, `npm` run in it.
4. `publish-image` publishes both as multi-arch tags.
5. Offline check scripts pass, including the generated-compose tests (byte-identical output for fleets without the file).
6. Docs updated (docs/instances.md, docs/upgrade.md, README).

## Promotion
All five criteria held (scope locked, forks resolved, deps mapped: GHCR + Docker, acceptance stateable, conversation converging). User approved `/opsx:propose`.
