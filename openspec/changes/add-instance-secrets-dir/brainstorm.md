# Brainstorm: per-instance secrets directory

## Background
The user wanted to give a bot (an orca instance) a kubectl config. The workaround found was to put the
kubeconfig in the instance's host `ssh/` directory, which is already mounted read-only. The user liked the
mount but not keeping non-SSH secrets under `ssh/`.

## Q1: Where do secret files go?
- A: add `<secrets root>/<name>/secrets/`, mounted read-only at `/home/orca/.secrets`. `ssh/` untouched.
- B: replace `ssh/` with `secrets/` (keys under `secrets/ssh/`). Tidier, but every install must move keys.

Chosen by the user: **A**.

## Agreed scope
- Optional directory, mounted only when it exists, in `orca-<name>` only.
- `setup-secrets.sh` creates it empty; preflight checks it like `ssh/` (uid 1000, dir 700, files 600).
- Fleet checks require read-only; host secrets doc covers it with a kubeconfig example
  (`KUBECONFIG` in `tokens.env`).
- Out of scope: `kubectl` in images, creating cluster credentials, moving anything out of `ssh/` or `tokens.env`.

## Acceptance
- `scripts/check-all.sh` passes, with cases for present, absent and loose permissions.
- Without the directory the generated `compose.yaml` is unchanged.
- User-run live check: a file in `/home/orca/.secrets` can be read and cannot be written.
