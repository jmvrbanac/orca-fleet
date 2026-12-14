## Why

Agents on dev boxes need Go, Rust, pyenv (with a current Python) and npm, but the published base image goes to every instance, prod included, and these tools add roughly a gigabyte plus a C toolchain. The image is also global today: all `orca-*` services share one `image:`. We need a lean base for prod and a heavier dev image, chosen per instance.

## What Changes

- Add an optional `fleet/instances/<name>/image` file naming the image for that instance; absent means the base image, so existing fleets are unchanged.
- `gen-compose.sh` emits an `image:` override on that instance's `orca-<name>` service only, and rejects an invalid file.
- `ensure-image.sh` and `update.sh` obtain every image the fleet uses (base plus each named one), and run the image checks on each before recreating containers.
- Add `image/Dockerfile.dev`, built from the base, installing Go, Rust (rustup), pyenv with the latest stable Python as global, and npm, with all versions pinned as `ARG`s.
- `publish-image` also builds, checks and publishes the dev image as a multi-arch tag.
- `check-fleet.sh` stops requiring one image for all `orca-*` services; `check-image.sh` gains dev-image checks.

## Capabilities

### New Capabilities
- `instance-image-selection`: per-instance `image` file, compose generation, image provisioning and checks for every image in use.
- `dev-image`: the dev image contents, pinning, publishing and checks.

### Modified Capabilities

## Impact

- Scripts: `scripts/gen-compose.sh`, `ensure-image.sh`, `update.sh`, `check-fleet.sh`, `check-image.sh`, `check-all.sh`, and their offline tests.
- New: `image/Dockerfile.dev`; `.github/workflows/publish-image.yml` and `checks.yml` extended.
- Docs: `docs/instances.md`, `docs/upgrade.md`, `README.md`.
- Compose output for fleets without an `image` file is unchanged byte for byte.
