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

## Dev image

`orca-fleet/dev:latest` (published as `ghcr.io/jmvrbanac/orca-fleet-dev:latest`, linux/amd64 and linux/arm64) is the base
image plus dev tools, built from `image/Dockerfile.dev`. It is opt-in per instance through the `image` file
([instances.md](instances.md#choosing-an-image-per-instance-image)); do not use it on prod instances. It is large: about
4 GB on disk once pulled (about 1 GB of compressed content to download), against about 1.3 GB (about 360 MB) for the base image.

Setting `ORCA_IMAGE=orca-fleet/dev:latest` (env or `.env`) makes the dev image the default for every instance. It is still
treated as the dev image: `ensure-image.sh` pulls it (or builds `image/Dockerfile.dev`), and `image/Dockerfile.custom` is not
applied to it.

One-time step after the first publish: GHCR creates the `orca-fleet-dev` package as **private**, and hosts pull it without
logging in, so their pull fails until it is public. In GitHub, open the repository owner's **Packages** →
`orca-fleet-dev` → **Package settings** → **Change visibility** → **Public**. Only needed once per package.

Contents:

- Go (`/usr/local/go`), Rust via rustup with the stable toolchain plus clippy and rustfmt (`RUSTUP_HOME=/opt/rustup`,
  proxies in `/usr/local/bin`), pyenv (`/opt/pyenv`) with the latest CPython installed and set as global, and Debian
  `nodejs` and `npm`.
- `/opt/rustup` and `/opt/pyenv` are owned by `orca`, so the agent can run `rustup toolchain install` and `pyenv install`.
  Those additions live in the container layer and are lost when the image is updated; use the home volume for anything that
  must persist.
- `CARGO_HOME` (`~/.cargo`), `GOPATH` (`~/go`) and the npm global prefix (`~/.npm-global`) point into the home volume, so
  installed crates, Go modules and global npm packages survive updates.

`scripts/update.sh` handles every image in use: it ensures each one (`ensure-image.sh --print-images` lists them: the
default image plus those named in `image` files), runs `check-image.sh` and `check-volumes.sh` on each, then recreates the
containers. With `ORCA_IMAGE_SOURCE=local` the dev image is built from `image/Dockerfile.dev` `FROM orca-fleet/golden:latest`
instead of pulled. `check-image.sh` reads the `org.orca-fleet.variant` label and, for `dev`, also requires `go`, `rustc`,
`cargo`, `pyenv`, `python` (the pyenv global) and `npm` to run, the same tools to be on `PATH` in a login shell
(`bash -l`; Debian's `/etc/profile` resets `PATH`, and the image's `/etc/profile.d/orca-dev.sh` puts the tool directories
back), and `/opt/pyenv` and `/opt/rustup` to be owned by `orca`.

Bumping versions: edit the `ARG`s at the top of `image/Dockerfile.dev` and the matching checksums, then rebuild.

- `GO_VERSION`, `GO_SHA256_AMD64`, `GO_SHA256_ARM64`: from [go.dev/dl](https://go.dev/dl/).
- `RUSTUP_INIT_VERSION`, `RUSTUP_INIT_SHA256_AMD64`, `RUSTUP_INIT_SHA256_ARM64`: the `.sha256` files next to the
  rustup-init binaries at `static.rust-lang.org/rustup/archive/<version>/<target>/`.
- `RUST_TOOLCHAIN`: the Rust release to install (currently `1.100.1`).
- `PYENV_GIT_TAG`: a pyenv release tag (currently `v2.9.0`). It is not called `PYENV_VERSION` because pyenv reads that
  variable as the Python version to use.
- `PYTHON_VERSION`: the CPython release to build and set global (currently `3.15.3`).

The build fails on a checksum mismatch rather than trusting a download. Current pins: Go 1.27.5, rustup-init 1.29.3, Rust
1.100.1, pyenv v2.9.0, CPython 3.15.3.

The image must stay free of secret-looking files, so the build strips the public test-fixture keys and certificates that
Go's standard library and CPython's test suite ship. pip's vendored `certifi` CA bundle is needed and kept; `check-image.sh`
allowlists exactly that file (`.../site-packages/pip/_vendor/certifi/cacert.pem`), so any other key-like file next to it
still fails the check.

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
