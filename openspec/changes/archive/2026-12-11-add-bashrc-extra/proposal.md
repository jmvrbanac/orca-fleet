## Why

Operators have no supported way to customise the shell inside an Orca instance. The image is shared and the home directory is a per-instance volume that shadows anything the image puts in `~/.bashrc`, so aliases, `PATH` entries and prompts mean editing inside the container by hand or forking the image. A git-identity problem showed the gap: the container only had what the host secrets provided. A small, opt-in, per-instance hook fixes this without per-instance images.

## What Changes

- A new opt-in per-instance file `fleet/instances/<name>/bashrc_extra`, in the user's git-ignored config.
- When it exists, the generator mounts it read-only at `/etc/orca/bashrc_extra` in `orca-<name>`; when absent, generated output is byte-identical to today.
- The image sources that file from `/etc/bash.bashrc` for interactive bash shells (not from `~/.bashrc`, which the home volume shadows).
- `check-fleet` asserts the mount shape; `check-image` asserts the hook line; docs explain scope and caveats.

**Scope of effect**
- From: no supported shell customisation.
- To: interactive shells (terminals, `docker compose exec orca-<name> bash`) load `bashrc_extra`; non-interactive commands the agent spawns do not.
- Reason: safe and predictable; agent-visible environment stays in `tokens.env`.
- Impact: non-breaking; fleets without the file are unchanged. Needs an image rebuild and a recreate of instances that use it.

## Capabilities

### New Capabilities
- `instance-shell-customization`: an opt-in, per-instance, read-only shell startup file for interactive shells, with its mount and image hook.

### Modified Capabilities

(none)

## Impact

- `image/Dockerfile`: one line appended to `/etc/bash.bashrc` at build time.
- `scripts/gen-compose.sh`: one conditional read-only volume line per instance.
- `scripts/check-fleet.sh`, `scripts/check-image.sh`, `scripts/check-gen-docker.sh` or a new generator check, plus golden coverage for the unchanged-output case.
- Docs: a new section in `docs/instances.md`, a pointer from `README.md`.
- Out of scope: other dotfiles (`~/.gitconfig`), `BASH_ENV`/non-interactive shells, fleet-wide defaults, secrets in the file.
