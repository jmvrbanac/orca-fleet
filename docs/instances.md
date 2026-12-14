# Instances

Your fleet config lives in `fleet/` (git-ignored; create it with `scripts/init-fleet.sh`, which copies
`examples/`). Each directory under `fleet/instances/` is one Orca instance. It holds only non-secret
config: `CLAUDE.md` (mounted read-only at `/home/orca/.claude/CLAUDE.md`) and `tailscale.env` (one line,
`TS_EXTRA_ARGS=--advertise-tags=tag:...`, read by the instance's sidecar). An instance may also have an optional `docker.env` (non-secret `DIND_MEM_LIMIT` / `DIND_CPUS`, may be empty) that
turns on its Docker sidecar; see [docker.md](docker.md). An optional `bashrc_extra` adds shell customisation (see [below](#shell-customisation-bashrc_extra)). Never put secrets here.

`compose.yaml` is generated from this directory by `scripts/gen-compose.sh` (run by `up.sh` and
`update.sh`). Do not edit it.

## Add an instance

1. Create `fleet/instances/<name>/CLAUDE.md` and `fleet/instances/<name>/tailscale.env`
   (lowercase letters, digits and hyphens in `<name>`). Copy an existing instance to start.
2. Create the host secrets in `${ORCA_FLEET_SECRETS:-/etc/orca-fleet}/<name>/` (`ts.env`, `ssh/`, `tokens.env`;
   see `docs/host-secrets.md`). The Tailscale key must carry the instance's tag.
3. Add the tag to `tagOwners`, and the ACL rules you want, in `fleet/policy.hujson` (`docs/acl.md`).
4. Run `scripts/check-fleet.sh`, then `scripts/up.sh -d`.

No image or compose change is needed. To drop an instance, remove its directory (its volumes stay until you delete them).

## "As me" vs "own principal"

There is no code or config difference. Whether an instance acts as you or as its own bot is
only which credentials are in its `tokens.env` and `ssh/`: put your own keys and tokens there
to act as you, or a bot account's to act as that principal.

## Shell customisation (`bashrc_extra`)

An optional file `fleet/instances/<name>/bashrc_extra` (git-ignored with the rest of `fleet/`) is
mounted read-only at `/etc/orca/bashrc_extra` in `orca-<name>` only, and sourced by the image's
`/etc/bash.bashrc`. It is a plain shell file, for example:

```
alias gs='git status -sb'
export PATH="$HOME/bin:$PATH"
export EDITOR=vim
```

Instances without the file are generated exactly as before. If the path exists but is not a regular
file, `gen-compose` fails with `instances/<n>/bashrc_extra must be a regular file`.

Limits:

- Interactive bash shells only: terminals you open yourself (for example `docker compose exec orca-<n> bash`). Not `bash -c`,
  and not scripts. Shells the agent spawns are unverified (see the last limit).
- It is sourced from `/etc/bash.bashrc`, which bash reads *before* `~/.bashrc`. Anything the stock `~/.bashrc` in the home
  volume also sets (`PS1`, `HISTSIZE`, `HISTCONTROL`, `alias ls=...`) is overridden by it, so use this file for new aliases,
  functions, `PATH` and environment variables, not for those.
- Do not symlink it: the mount follows the link, so a link to another file mounts that file's content into the container.
- It runs in the agent's shell, so it must hold no secrets. Environment variables the agent needs belong
  in `tokens.env` (see the git identity section in [host-secrets.md](host-secrets.md)).
- The container user (uid 1000) must be able to read it. The default mode 0644 is fine; a 0600 file owned
  by another user is silently skipped.
- Adding or removing the file needs `scripts/up.sh -d`, which regenerates `compose.yaml` (plain `docker compose up` reuses the old file and
  never adds the mount).
- Recreate after editing: `docker compose up -d --force-recreate orca-<name>`. Editors that replace the
  file leave the old inode mounted, so a plain restart can keep serving the old content.
- The image must be rebuilt once to carry the hook: `scripts/update.sh` or `scripts/ensure-image.sh --rebuild`.
- The mount is read-only; the container cannot rewrite the file. A failing command in it affects only the
  shell that sources it.
- Terminals opened from the Orca IDE load the file (confirmed on `work`, see [acceptance](acceptance.md) 6.6). Shells the
  agent itself spawns are unverified.

Rollback: delete the file and run `scripts/up.sh -d` straight away. If the container restarts in between (for example a host
reboot), Docker can create a root-owned directory at the missing path, and `gen-compose` then refuses until you `sudo rm -r` it.

### Example: an ssh-agent for passphrase-protected keys

The image does not start an `ssh-agent`, so `ssh-add` fails with "Could not open a connection to your authentication
agent". A key without a passphrase in `~/.ssh` needs no agent: plain `ssh` reads it directly. For a passphrase-protected
key, this `bashrc_extra` snippet starts one agent per container and shares it across terminals (the agent and its keys
are lost when the container restarts):

```
export SSH_AUTH_SOCK=/tmp/ssh-agent.sock
ssh-add -l >/dev/null 2>&1
if [ $? -eq 2 ]; then   # 2 = no agent reachable (1 = agent running, no keys)
  rm -f "$SSH_AUTH_SOCK"; eval "$(ssh-agent -a "$SSH_AUTH_SOCK" -s)" >/dev/null
fi
ssh-add -l >/dev/null 2>&1 || ssh-add ~/.ssh/id_ed25519 2>/dev/null
```

Replace `id_ed25519` with your key's name. `~/.ssh` is the read-only mount of the host's `ssh/` directory. Keys must be a
classical type (ed25519 recommended): OpenSSH cannot load post-quantum authentication keys ("unknown or unsupported key type").

## Notes

- Only `scripts/up.sh` enforces the host-secrets preflight. Other `docker compose` subcommands bypass it.
- `docker compose config` prints `env_file` secrets in clear text. Never paste its output; use `--no-env-resolution`.
- After restarting a sidecar, restart the matching `orca-<name>` container too (stale network namespace). With Docker enabled, recreate `dind-<name>` as well.
- Version your config privately with `git init` inside `fleet/`.
