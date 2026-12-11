## Context

`/home/orca` is a named volume per instance (`<name>-claude`), so files the image places in the home directory are shadowed by what the volume already holds. `/etc` is not shadowed. The image runs as `orca`; root-owned files must be written during the build. The generator already mounts the per-instance `CLAUDE.md` read-only from the user's git-ignored `fleet/`, so one more optional mount follows an existing pattern. Docker creates a directory when a bind-mount source file is missing, so any such mount must be conditional on the file existing. Debian's `/etc/bash.bashrc` returns early for non-interactive shells and is sourced by `/etc/profile` for login shells.

## Goals / Non-Goals

**Goals:**
- Let an operator customise interactive shells per instance without forking the image.
- Work on existing instances and volumes, with no per-instance images.
- Leave fleets that do not use it byte-identical, and keep the agent from editing its own shell start-up.

**Non-Goals:**
- Non-interactive shells (`BASH_ENV`), other dotfiles (`~/.gitconfig`), fleet-wide defaults, a `bashrc.d/` directory, secrets handling.

## Decisions

### D1: System-wide hook in `/etc/bash.bashrc`
- **Choice**: at build time append `[ -r /etc/orca/bashrc_extra ] && . /etc/orca/bashrc_extra` to `/etc/bash.bashrc`.
- **Rationale**: not shadowed by the home volume; reaches existing instances after an image rebuild; covers login shells through `/etc/profile`.
- **Alternatives considered**: `~/.bashrc` in the image (shadowed, never reaches existing volumes); bind-mount over `/home/orca/.bashrc` (replaces the in-volume file, fragile over a volume path); `BASH_ENV` (reaches every `bash -c`, can break agent tools; deferred).

### D2: Optional read-only single-file mount, emitted only when the file exists
- **Choice**: `$ref/instances/$n/bashrc_extra:/etc/orca/bashrc_extra:ro` in the `orca-<n>` volumes, only if `instances/<n>/bashrc_extra` is a regular file.
- **Rationale**: avoids Docker auto-creating a directory at the source; keeps no-file output byte-identical; read-only stops the agent rewriting its own start-up.
- **Alternatives considered**: always mount a directory (changes every fleet's output); mount a default empty file (same).

### D3: Single file, not a directory
- **Choice**: `bashrc_extra` only.
- **Rationale**: smallest surface; a `bashrc.d/` directory can be added later without breaking the file.

### D4: Checks assert the resolved config and the image
- **Choice**: `check-fleet` verifies, from `docker compose config`, that at most one mount targets `/etc/orca/bashrc_extra`, it is read-only, it belongs to `orca-*` only, and the source is the instance's own file; `check-image` verifies the hook line is in `/etc/bash.bashrc` and the image ships no `/etc/orca/bashrc_extra`. The generator test covers byte-identical output without the file and the exact mount line with it, with mutation tests.
- **Rationale**: matches how the Docker sidecar checks work; the hook is a security-relevant surface.

## Risks / Trade-offs

- [Single-file bind mounts go stale when an editor replaces the file (write-and-rename)] → Mitigation: docs say to recreate the container after editing.
- [A broken file breaks that interactive shell, and a slow one slows every login] → Mitigation: sourced only in interactive shells; errors do not abort the shell; documented.
- [The file runs in the agent's shell and is visible to it] → Mitigation: docs forbid secrets and point to `tokens.env` for variables.
- [Non-interactive agent commands do not see it] → Trade-off accepted (scope A); documented, and `BASH_ENV` is a possible follow-up.

## Migration Plan

Rebuild the image (`scripts/ensure-image.sh --rebuild`, or `scripts/update.sh`), add `fleet/instances/<name>/bashrc_extra`, run `scripts/up.sh -d` (regenerates compose and recreates `orca-<name>`). Rollback: delete the file and run `scripts/up.sh -d`; the home volume is untouched. Instances without the file are not recreated differently from today.

## Open Questions

- Whether Orca's and Claude's own spawned shells ever start interactive; if so they would also load the file. Verify live during acceptance and document the observed behaviour.
