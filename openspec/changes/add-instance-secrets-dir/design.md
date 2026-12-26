## Context

`gen-compose.sh` mounts `<secrets root>/<name>/ssh` at `/home/orca/.ssh:ro` for every instance. Optional mounts
already exist for `fleet/instances/<name>/bashrc_extra`; this one differs because its source is on the host
under the secrets root, not in the fleet directory.

## Goals / Non-Goals

**Goals:** a read-only place for secret files per instance, with the same protection as `ssh/`.

**Non-Goals:** image changes, `kubectl`, credential creation or rotation, changes to `ssh/` or `tokens.env`.

## Decisions

### D1: Separate directory
- **Choice**: add `secrets/` beside `ssh/`.
- **Alternatives**: replace `ssh/` with `secrets/ssh/` (forces every install to move keys).

### D2: Optional mount, detected on the host
- **Choice**: `gen-compose.sh` adds the mount only when the directory exists, resolving the root as
  `FLEET_SECRETS_DIR`, else `ORCA_FLEET_SECRETS`, else `/etc/orca-fleet` (the order `up.sh` uses). The emitted
  source stays `${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/<name>/secrets`.
- **Rationale**: a mandatory directory would fail preflight on existing installs after an update.

### D3: Real directories only
- **Choice**: a symlink or non-directory at that path is an error in `gen-compose.sh` and preflight.
- **Rationale**: a link would mount whatever it points to. `setup-secrets.sh` already refuses symlinks.

### D4: Same rules as `ssh/`
- **Choice**: owner `FLEET_UID` (1000) for everything, directory 700, files 600; share the existing helpers.

## Risks / Trade-offs

- [Every agent process can read the files] → same as `ssh/` and `tokens.env`; docs say to use narrow,
  revocable credentials, and the prod checklist covers `secrets/`.
- [Directory removed without regenerating; Docker recreates it as root] → docs say to run `scripts/up.sh -d`
  after removing it; preflight reports the wrong owner.
- [Docker leaves an empty `~/.secrets` in the home volume after removal] → harmless, accepted.

## Migration Plan

Existing installs are unaffected until they run `setup-secrets.sh` or create the directory, then
`scripts/up.sh -d`. Rollback: remove the directory and run `scripts/up.sh -d`.

## Open Questions

None.
