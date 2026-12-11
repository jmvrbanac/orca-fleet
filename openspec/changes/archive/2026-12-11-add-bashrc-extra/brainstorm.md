# Brainstorm: add-bashrc-extra (raw capture)

## Request (user)

"We also should have a bashrc_extra or something as well, so people can customize." Raised after a git-identity
problem inside an Orca container (name missing, email present via `tokens.env`); the answer was env vars in
`tokens.env`, and the user wanted a general hook for per-instance shell customisation. Decided to run it as an
OpenSpec change (new feature, touches image + generator + checks).

## Context found (recon, read-only)

- The container's home `/home/orca` is a named volume (`<name>-claude`), so anything the image puts in `~/.bashrc`
  is shadowed on existing instances; a `~/.bashrc` hook would not reach them.
- `/etc/bash.bashrc` is root-owned and not shadowed by the volume; `/etc/profile` sources it for bash login shells.
  The image runs as `orca`, so the hook line must be added at build time while still root.
- Debian's `/etc/bash.bashrc` returns early for non-interactive shells. It covers `docker compose exec orca-<n> bash`
  and Orca terminals, not `bash -c ...` or scripts the agent spawns.
- The generator already mounts per-instance `CLAUDE.md` read-only
  (`$ref/instances/$n/CLAUDE.md:/home/orca/.claude/CLAUDE.md:ro`), so one more conditional mount follows an existing
  pattern. `fleet/` is git-ignored, so the file is the user's, never committed.
- Docker creates a *directory* at the target when a bind-mount source file does not exist, so the mount must only be
  emitted when the file exists.

## Decision log

- Q1 What should `bashrc_extra` reach? A: interactive shells only (user chose A). B (also non-interactive via
  `BASH_ENV`) rejected for now: it runs on every `bash -c`, a slow or broken file would affect every agent command.
  Agent-visible environment variables stay in `tokens.env` (documented).
- Location: `fleet/instances/<name>/bashrc_extra` (git-ignored config, next to `CLAUDE.md`, `docker.env`).
- Mount: read-only at `/etc/orca/bashrc_extra`, only when the file exists; fleets without it generate
  byte-identical output (the existing golden test enforces that).
- Hook: one line appended to `/etc/bash.bashrc` at image build: source the file if readable. Not `~/.bashrc`.
- Single file, not a `bashrc.d/` directory (YAGNI; a directory can be added later without breaking the file).
- Out of scope: `~/.gitconfig` and other dotfiles, `BASH_ENV`/non-interactive shells, per-fleet (all-instances)
  defaults, secrets in the file (it runs in the agent's shell, and is visible to the agent).

## Approaches considered

1. **System hook + optional read-only file mount (chosen).** Works on existing volumes, no per-instance image,
   opt-in, byte-identical when unused.
2. `~/.bashrc` in the image: shadowed by the home volume, never reaches existing instances. Rejected.
3. Mount directly over `/home/orca/.bashrc`: replaces the user's own in-volume rc file, fights the volume, and a
   single-file bind over a volume path is fragile. Rejected.
4. `BASH_ENV` + file: also reaches agent commands, but runs everywhere and can break tools. Deferred (option B).

## Calls I made (for the user to check)

- A bind-mounted single file loses its link if an editor replaces the file's inode (`vim`/`sed -i` write-and-rename):
  the running container keeps the old content until recreated. Docs say "recreate the container after editing":
  `docker compose up -d --force-recreate orca-<name>`.
- Errors inside the file affect only that interactive shell; sourcing does not abort the shell.
- A missing or empty file is fine. A file that exists but is a directory is rejected by `check-fleet`/generator.
- Mount is read-only so the agent cannot rewrite its own shell startup from inside the container.

## Size and acceptance

Small change. Acceptance: `scripts/check-all.sh` passes; no-bashrc fleets generate byte-identical compose
(golden); with the file the generated service has exactly one `:ro` mount at `/etc/orca/bashrc_extra` and no other
change; `check-image` asserts the hook line is in `/etc/bash.bashrc`; live check: an alias from the file works in
`docker compose exec orca-<n> bash`.
