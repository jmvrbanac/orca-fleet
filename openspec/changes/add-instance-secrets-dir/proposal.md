## Why

Instances can receive secret values (`tokens.env`) and SSH keys (`ssh/`), but there is no place for other
secret files such as a kubeconfig. The only workaround is to put them in `ssh/`, which mixes unrelated
credentials and makes review and revocation harder. A dedicated directory keeps `ssh/` for SSH.

## What Changes

- New optional host directory `<secrets root>/<name>/secrets/`, mounted read-only at `/home/orca/.secrets`
  in `orca-<name>` only.
- `scripts/setup-secrets.sh` creates it empty; `scripts/preflight.sh` checks its owner and modes.
- `scripts/check-fleet.sh` requires the mount to be read-only and to belong to that instance.
- `docs/host-secrets.md` documents it, with a kubeconfig example.
- Non-breaking: without the directory the generated `compose.yaml` is unchanged.

Out of scope: `kubectl` in any image, creating cluster credentials, moving anything out of `ssh/` or `tokens.env`.

## Capabilities

### New Capabilities
- `instance-secrets-dir`: optional per-instance read-only directory for secret files.

### Modified Capabilities

## Impact

`scripts/gen-compose.sh`, `preflight.sh`, `setup-secrets.sh`, `check-fleet.sh`, `check-all.sh`, offline tests,
`docs/host-secrets.md`. No image, ACL or dependency changes.
