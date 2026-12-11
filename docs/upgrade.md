# Upgrading the golden image

The fleet runs from the single image `orca-fleet/golden:latest`. By default `scripts/ensure-image.sh` and `scripts/update.sh`
pull it from `ghcr.io/jmvrbanac/orca-fleet` (see "Prebuilt image" below). To upgrade Orca or the
Claude CLI, bump `ORCA_VERSION` / `CLAUDE_VERSION` in `image/Dockerfile` (the Orca tarball is
verified against the release sha256 file at build time), push so the `publish-image` workflow builds it, then run
`scripts/update.sh` (or the steps by hand). To build from your checkout instead, for example to test an `image/` edit before pushing,
set `ORCA_IMAGE_SOURCE=local` (see below):

```bash
scripts/ensure-image.sh --rebuild                    # pulls the base (or builds it with ORCA_IMAGE_SOURCE=local), then your custom image if any
scripts/check-image.sh orca-fleet/golden:latest      # must print PASS
docker compose up -d --force-recreate
```

`--force-recreate` replaces the containers with ones from the new image and re-attaches the
same named volumes, so instance state is kept.

## Docker sidecar image

For instances with `docker.env`, `scripts/update.sh` also pulls the pinned `docker:*-dind-rootless` sidecar image and
recreates `dind-<name>` and `orca-<name>` with the rest (`--force-recreate`). The sidecar shares the network namespace
of `ts-<name>`, so whenever `ts-<name>` is recreated, `dind-<name>` and `orca-<name>` must be recreated too (stale
netns); a full `up -d --force-recreate` does this. Inner images and volumes stay in `<name>-docker`. Inner containers
stop during the recreate and do not come back unless they have a restart policy. See [docker.md](docker.md).

## Never use `docker compose down -v` to upgrade

`docker compose down -v` deletes the named volumes. That destroys each instance's Orca
identity, pairing state, session history and Claude login. Use `docker compose down`
(without `-v`) or `up -d --force-recreate` instead.

## How identity persists

Nothing instance-specific is baked into the image: there is no `/home/orca/.ssh`, no
`~/.config/orca`, and no keys or tokens (`scripts/check-image.sh` enforces this). Orca
creates its identity on first start under `/home/orca/.config/orca` (for example
`host-installation.json` and the credential key), and Claude keeps its state in
`/home/orca/.claude`. Each instance mounts its own named volume at `/home/orca`, so identity
is created once per instance, lives in that volume, and survives container recreation and
image upgrades. Because every instance starts from an empty identity, instances do not
share one; if you ever clone a volume, set a unique `ORCA_INSTANCE_ID` or run
`orca-ide serve reset-identity`.

Verify persistence with `scripts/check-volumes.sh` (uses a throwaway volume and containers,
and cleans up after itself).

## Runtime configuration

- `ORCA_PAIRING_ADDRESS` (required): address clients use to reach the instance; the
  entrypoint exits with an error if it is unset.
- `ORCA_PORT` (default `6768`): port `orca-ide serve` listens on inside the container.

## Base image and custom image

The default image is the base, `orca-fleet/golden:latest`, built from `image/Dockerfile`;
`scripts/up.sh` builds it when missing. To add your own tools, copy `image/Dockerfile.custom.example`
to `image/Dockerfile.custom` (git-ignored), edit it, and put `ORCA_IMAGE=my-fleet:latest` in a
git-ignored `.env`. `scripts/ensure-image.sh` then builds it `FROM` the base, and compose runs it
for every instance. `--rebuild` rebuilds both, so a custom image follows a new base. Keep it free of
secrets and per-instance state; run `scripts/check-image.sh my-fleet:latest` after building.

## Prebuilt image (default)

The `publish-image` workflow builds the image, runs `check-image.sh` and `check-volumes.sh` on it, and only then pushes it to
`ghcr.io/jmvrbanac/orca-fleet` (tags `latest`, `YYYYMMDD`, `sha-<commit>`; linux/amd64 and linux/arm64, built natively and checked on each). It runs when `image/` changes on
`master`, weekly, and on demand.

`scripts/ensure-image.sh` and `scripts/update.sh` pull `ghcr.io/jmvrbanac/orca-fleet:latest` by default, tag it as
`orca-fleet/golden:latest`, and run the same `check-image.sh` before recreating containers. A failed pull stops with an
error; it never silently builds locally. A custom image (`ORCA_IMAGE`, see above) is still built `FROM` that base.

To build from `image/Dockerfile` in your checkout instead (after editing `image/` or when offline), put this in `.env` in the repo root or export it:

```
ORCA_IMAGE_SOURCE=local
```

Edits to `image/` have no effect on a host using the default until the workflow has published them.
