# Host secrets

Secrets live on the Docker host, outside the repository. Root directory:
`${ORCA_FLEET_SECRETS:-/etc/orca-fleet}` (set `ORCA_FLEET_SECRETS` to use another location;
`scripts/check-fleet.sh` and `scripts/up.sh` also honour `FLEET_SECRETS_DIR`).

```
<root>/<name>/
  ts.env       TS_AUTHKEY=tskey-...   (key created with this instance's tag)
  ssh/         this instance's SSH keys (id_*, known_hosts, config)
  tokens.env   KEY=value lines: GitHub, Linear, Slack and similar tokens
  secrets/     optional: credential files, mounted read-only at /home/orca/.secrets
```

### Git identity

Git needs both a name and an email to commit, and the container has no `~/.gitconfig`. Put the identity in
`tokens.env` as environment variables (all four, so author and committer match):

```
GIT_AUTHOR_NAME=Your Name
GIT_AUTHOR_EMAIL=you@example.com
GIT_COMMITTER_NAME=Your Name
GIT_COMMITTER_EMAIL=you@example.com
```

With only the email set, `git commit` fails with "Author identity unknown". Env files are read when the
container is created, so recreate it after editing: `docker compose up -d --force-recreate orca-<name>`.
(Or run `git config --global user.name ...` once inside the container; that lands in the instance's home volume
and survives recreates, but is not reproducible from the host.)

### Credential files (`secrets/`)

For credentials that have to be a file, put them in `<root>/<name>/secrets/`. It is optional; when present it is
mounted read-only at `/home/orca/.secrets` in `orca-<name>` only, and every process in that instance can read it.
Run `scripts/up.sh -d` after adding or removing the directory. After removing it this matters because the old
`compose.yaml` still mounts it: Docker can recreate the path owned by root, and preflight then fails.

For example, a kubeconfig:

```
sudo install -d -m 700 -o 1000 -g 1000 /etc/orca-fleet/<name>/secrets
sudo install -m 600 -o 1000 -g 1000 ./kubeconfig /etc/orca-fleet/<name>/secrets/kubeconfig
```

Then add `KUBECONFIG=/home/orca/.secrets/kubeconfig` to that instance's `tokens.env` and run `scripts/up.sh -d`.
The image does not include `kubectl`.

## Quick setup

After `scripts/init-fleet.sh` and editing your instances, run:

```
scripts/setup-secrets.sh --dry-run   # show what it would do
scripts/setup-secrets.sh             # create the layout below for every instance in fleet/instances/
```

It creates the directories (including an empty `secrets/`) and empty `ts.env` / `tokens.env` files with the modes and owners
described here, fixes the mode or owner of anything that already exists, and uses `sudo` only for
the steps your user cannot do itself. It never writes secret values and never overwrites a file's
content, so it is safe to re-run. It prints a to-do per instance (the auth key and its tag, tokens,
ssh keys) for you to fill in; then run `scripts/preflight.sh`. The manual commands below do the same thing.
Run it as your normal user, not with `sudo`: it owns the `*.env` files by you (what `scripts/up.sh` needs). If you
run compose as root instead, chown those files to root afterwards. It refuses a secrets root that already holds
anything other than instance directories (so a mistyped `FLEET_SECRETS_DIR=/etc` is rejected) and refuses symlinks.

Modes: directories `chmod 700`, files (including everything under `ssh/` and `secrets/`) `chmod 600`.
`ssh/` and `secrets/` are mounted into the container read-only (`.ssh:ro`, `.secrets:ro`). The `*.env` files are not mounted:
compose reads them (`env_file`) and passes their values in as container environment variables.
That is an accepted deviation from "mounted read-only" for those: the values are visible to
`docker inspect` and are inherited by every process in an Orca terminal (including `TS_AUTHKEY`
in the sidecar and the tokens in the orca container).

The instance's tag is not a secret: it lives in your fleet directory at `fleet/instances/<name>/tailscale.env`
(`TS_EXTRA_ARGS=--advertise-tags=tag:...`), a second `env_file` of the sidecar. Never put the
auth key there.
`name` is `personal-main` (tag `tag:orca-personal`), `work-dev-1` (tag `tag:orca-work-dev`) or
`work-prod-1` (tag `tag:orca-work-prod`).

```
# parents and env files owned by you (the user who runs scripts/up.sh and docker compose)
sudo install -d -m 700 -o "$(id -u)" -g "$(id -g)" /etc/orca-fleet /etc/orca-fleet/<name>
sudo install -m 600 -o "$(id -u)" -g "$(id -g)" /dev/null /etc/orca-fleet/<name>/ts.env     # then edit
sudo install -m 600 -o "$(id -u)" -g "$(id -g)" /dev/null /etc/orca-fleet/<name>/tokens.env # then edit
# ssh/ and, if you use it, the optional secrets/: owned by the container uid 1000 (files 600, dirs 700)
sudo install -d -m 700 -o 1000 -g 1000 /etc/orca-fleet/<name>/ssh
sudo install -d -m 700 -o 1000 -g 1000 /etc/orca-fleet/<name>/secrets
```

Ownership: the container runs as uid 1000 (`orca`), and OpenSSH requires keys to be owned by
the running user, so `ssh/` and every file in it must be owned by uid 1000; the same applies to
`secrets/`, so the container can read it (override the
expected uid for the preflight with `FLEET_UID`). The `*.env` files are read by the user
running `docker compose` (compose injects them), not by the container: they must be
readable by that user, so the commands above own them by you (if you run compose with sudo
instead, own them by root and run `sudo scripts/up.sh`). The parent directories must be
traversable by the same user. If a path exists but cannot be read, preflight says
"cannot read ... (permission?)" rather than "missing".

Warning: `docker compose config` prints `env_file` contents (including `TS_AUTHKEY` and tokens)
in clear text. Do not paste its output anywhere. Use `docker compose config --no-env-resolution`.

The Tailscale auth key should be reusable-off, pre-approved, and carry exactly the instance's tag.

## Narrow credentials for work-prod-1

The prod approval gate relies on agent behavior and is not network-enforced
(see `docs/prod-approval.md`), so the prod instance must hold only what deployment needs.
Before first start, and whenever you rotate, review `<root>/work-prod-1/` against this list:

- [ ] `ssh/` holds deploy keys only: one key per repo or host, each registered as a read-only
      or write deploy key on that single repo/host. No personal key, no key reused from another instance.
- [ ] `tokens.env` holds repo-scoped tokens only (for example a fine-grained token limited to the
      deployed repos). No personal access token, no org-wide token, no admin scope.
- [ ] `ts.env` holds a key carrying exactly `tag:orca-work-prod`.
- [ ] No other instance's secrets path appears in the generated `compose.yaml` for `orca-work-prod-1`
      (from the secrets root it uses only `work-prod-1/ssh`, `work-prod-1/secrets` and `work-prod-1/tokens.env`).
- [ ] `secrets/` holds only narrow, revocable deploy credentials.
- [ ] Each credential can be revoked independently; note where to revoke it.

## Preflight and starting

`scripts/preflight.sh` fails with a message naming each missing path or loose mode.
`scripts/up.sh [-d] [service...]` runs it and refuses to call `docker compose up` on failure.
Always start the fleet through `scripts/up.sh`.

## User-run verification (needs a real Tailscale key; not run in CI or by the implementer)

1. Create the secrets above, then `scripts/check-fleet.sh` (expect `OK: fleet checks passed`)
   and `scripts/up.sh -d`. `docker compose ps` shows six healthy services (three `ts-*`, three `orca-*`);
   in particular every `ts-*` must report `healthy` (its healthcheck probes containerboot's
   `/healthz` endpoint; if a sidecar stays `starting` or `unhealthy`, no `orca-*` will start).
   In the Tailscale admin console each node `ts-<name>` appears with its own tag.
2. Sidecar-down: `docker compose stop ts-work-dev-1`, then
   `docker compose exec orca-work-dev-1 curl -m 3 -sS https://example.com`.
   Expected: fails. The orca container has only the sidecar's network namespace, so when the
   sidecar stops it loses all networking (while running it does egress through the sidecar's
   bridge, by design). check-fleet.sh asserts statically that no orca-* has `ports:`,
   `networks:` or a non-`service:` network mode. Restart with `docker compose start ts-work-dev-1`, then also
   `docker compose restart orca-work-dev-1` (the orca container keeps the old, stale network namespace).
3. Missing secret: `sudo mv /etc/orca-fleet/work-dev-1/ssh /etc/orca-fleet/work-dev-1/ssh.off`, then
   `scripts/up.sh -d orca-work-dev-1`.
   Expected: exits non-zero with `PREFLIGHT FAIL: missing secret directory /etc/orca-fleet/work-dev-1/ssh`
   and no `docker compose up` is run. Restore with `sudo mv .../ssh.off .../ssh`.
4. Outbound: from `orca-work-dev-1` reach another tailnet node the ACL allows (for example
   `docker compose exec orca-work-dev-1 curl -m 5 -sS http://<other-node>:6768`) to confirm
   kernel-mode networking (`TS_USERSPACE=false`) works for outbound connections.
5. Docker-path wall (per-instance bridge networks): each of these must FAIL (name not
   resolved, no route or timeout), because every `ts-*` sits on its own network:
   `docker compose exec orca-work-dev-1 curl -m3 http://ts-personal-main:6768`,
   `docker compose exec orca-personal-main curl -m3 http://ts-work-dev-1:6768`, and
   `docker compose exec orca-work-dev-1 curl -m3 http://ts-work-prod-1:6768` (dev to prod
   must go over the tailnet, not the Docker bridge).
6. Pairing: in the Orca IDE (Settings, Remote Orca Servers) pair with the printed link for
   `ts-<name>` (from a device allowed by the ACL); the server's logs show the link
   (`docker compose logs orca-<name>`). Pairing codes are read from the container logs, so they
   persist in the Docker log driver's files on the host. Treat the logs as sensitive.
   To get a new link without restarting (a restart can print the same code again, and a used or replaced link
   shows "no longer valid"): `docker compose exec orca-<name> orca-ide pair --address ts-<name> --rotate`.
   `--address` is the host the client dials (the sidecar's tailnet name); without it Orca picks a Docker-internal address.
   `--rotate` replaces the unused link; devices that already paired keep their access. `orca-ide pair devices` lists
   paired devices and `orca-ide pair revoke <id>` removes one.
