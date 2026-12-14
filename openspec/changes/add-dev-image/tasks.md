## 1. Per-instance image in gen-compose

- [x] 1.1 Add `image` file validation and the `orca-<name>` image override to `scripts/gen-compose.sh`
- [x] 1.2 Add `scripts/check-gen-image.sh` (valid file, errors, scope, docker+image together, byte-identical without the file) and register it in `scripts/check-all.sh`
- [x] 1.3 Relax `scripts/check-fleet.sh` to per-instance image expectations and add mutation tests

## 2. Provisioning and update

- [x] 2.1 Add `--print-images` and multi-image provisioning (base, dev, custom, unknown) to `scripts/ensure-image.sh`, with fake-docker tests in `scripts/check-ensure-image.sh`
- [x] 2.2 Make `scripts/update.sh` check every image in use; update `scripts/check-update.sh`

## 3. Dev image

- [x] 3.1 Write `image/Dockerfile.dev` (pinned ARGs, Go, Rust, pyenv + latest Python global, npm, ownership, ENV, label)
- [x] 3.2 Add dev-image checks keyed on the variant label to `scripts/check-image.sh`
- [x] 3.3 Build locally for the host architecture and run `check-image.sh` and `check-volumes.sh` on it

## 4. Publishing

- [x] 4.1 Extend `.github/workflows/publish-image.yml` to build, check and publish the dev image per architecture and merge multi-arch tags
- [x] 4.2 Extend `.github/workflows/checks.yml` image checks to build and check the dev image

## 5. Documentation and verification

- [x] 5.1 Update `docs/instances.md` (the `image` file), `docs/upgrade.md` (dev image, bumping versions) and `README.md`
- [x] 5.2 Run `scripts/check-all.sh` and `openspec validate add-dev-image`; confirm generated compose is byte-identical for the existing fleet
