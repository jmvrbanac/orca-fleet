# dev-image Specification

## Purpose

TBD - created by archiving change add-dev-image. Update Purpose after archive.

## Requirements

### Requirement: Dev image contents
The dev image SHALL be built from the base image by `image/Dockerfile.dev` and MUST provide Go, Rust (`rustc`, `cargo`, `rustup`, `clippy`, `rustfmt`), pyenv with the latest stable CPython installed and set global, and npm, all available on `PATH` for the `orca` user, in addition to everything in the base image.

#### Scenario: Tools run
- **WHEN** the dev image is run as the `orca` user
- **THEN** `go version`, `rustc --version`, `cargo --version`, `pyenv --version`, `python --version` and `npm --version` succeed and `python` is the pyenv global version

### Requirement: Not hidden by the home volume
The tools MUST be installed outside `/home/orca` (`/usr/local`, `/opt`), with writable per-user state (`CARGO_HOME`, `GOPATH`, npm global prefix) under `/home/orca`, so a volume mounted at `/home/orca` does not hide them.

#### Scenario: Volume mounted over home
- **WHEN** an empty volume is mounted at `/home/orca`
- **THEN** all tools still run and `cargo`, `go` and `npm -g` can write their state

### Requirement: Agent-installable toolchains
`/opt/pyenv` and `/opt/rustup` SHALL be owned by the `orca` user so `pyenv install` and `rustup toolchain install` work without root.

#### Scenario: Install another Python
- **WHEN** the `orca` user runs `pyenv install` for another version
- **THEN** it succeeds without privilege escalation

### Requirement: Pinned and verified
Every tool version MUST be a build `ARG` in `image/Dockerfile.dev`, and downloaded binaries MUST be verified against a published checksum, failing the build on mismatch.

#### Scenario: Checksum mismatch
- **WHEN** a downloaded Go or rustup artifact does not match its published sha256
- **THEN** the image build fails

### Requirement: Same image guarantees as the base
The dev image MUST pass the existing `check-image.sh` secret and state scans and `check-volumes.sh`, and `check-image.sh` MUST additionally verify the tools when the image carries the label `org.orca-fleet.variant=dev`.

#### Scenario: Dev checks
- **WHEN** `check-image.sh` runs on the dev image
- **THEN** it prints PASS only if the base scans and the tool checks all pass

### Requirement: Multi-arch publication
`publish-image` SHALL build the dev image on native amd64 and arm64 runners from the matching per-architecture base, check it, and publish `latest`, date and `sha` multi-arch tags to `ghcr.io/jmvrbanac/orca-fleet-dev` only after the checks pass.

#### Scenario: Check failure
- **WHEN** the dev image fails its checks on either architecture
- **THEN** no dev tag is published
