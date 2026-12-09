# Host secrets

Secrets live on the Docker host, outside the repository. Root directory:
`${ORCA_FLEET_SECRETS:-/etc/orca-fleet}` (set `ORCA_FLEET_SECRETS` to use another location;
`scripts/check-fleet.sh` and `scripts/up.sh` also honour `FLEET_SECRETS_DIR`).

```
<root>/<name>/
  ts.env       TS_AUTHKEY=tskey-...   (key created with this instance's tag)
  ssh/         this instance's SSH keys (id_*, known_hosts, config)
  tokens.env   KEY=value lines: GitHub, Linear, Slack and similar tokens
```

Modes: directories `chmod 700`, files (including everything under `ssh/`) `chmod 600`.
All are mounted into containers read-only (`ssh/` as `.ssh:ro`; `*.env` via `env_file`).
`name` is `personal-main` (tag `tag:orca-personal`) or `work-dev-1` (tag `tag:orca-work-dev`).

```
sudo install -d -m 700 /etc/orca-fleet /etc/orca-fleet/<name> /etc/orca-fleet/<name>/ssh
sudo install -m 600 /dev/null /etc/orca-fleet/<name>/ts.env     # then edit
sudo install -m 600 /dev/null /etc/orca-fleet/<name>/tokens.env # then edit
sudo chown -R 1000:1000 /etc/orca-fleet/<name>/ssh   # keys 600, dir 700
```

Ownership: the container runs as uid 1000 (`orca`), and OpenSSH requires keys to be owned by
the running user, so `ssh/` and every file in it must be owned by uid 1000 (override the
expected uid for the preflight with `FLEET_UID`). The `*.env` files are read by the user
running `docker compose` (compose injects them), not by the container: they must be
readable by that user, so own them by that user (or root, if you run compose with sudo).
The parent directories must be traversable by the same users.

Warning: `docker compose config` prints `env_file` contents (including `TS_AUTHKEY` and tokens)
in clear text. Do not paste its output anywhere. Use `docker compose config --no-env-resolution`.

The Tailscale auth key should be reusable-off, pre-approved, and carry exactly the instance's tag.

## Preflight and starting

`scripts/preflight.sh` fails with a message naming each missing path or loose mode.
`scripts/up.sh [-d] [service...]` runs it and refuses to call `docker compose up` on failure.
Always start the fleet through `scripts/up.sh`.

## User-run verification (needs a real Tailscale key; not run in CI or by the implementer)

1. Create the secrets above, then `scripts/check-fleet.sh` (expect `OK: fleet checks passed`)
   and `scripts/up.sh -d`. `docker compose ps` shows four healthy services (two `ts-*`, two `orca-*`).
   In the Tailscale admin console each node `ts-<name>` appears with its own tag.
2. Sidecar-down: `docker compose stop ts-work-dev-1`, then
   `docker compose exec orca-work-dev-1 curl -m 3 -sS https://example.com`.
   Expected: fails (no network; no fallback to host or bridge). The orca container's
   network namespace belongs to the sidecar; check-fleet.sh asserts statically that no
   `ports:`, `networks:` or host network is configured. Restart with `docker compose start ts-work-dev-1`, then also
   `docker compose restart orca-work-dev-1` (the orca container keeps the old, stale network namespace).
3. Missing secret: `sudo mv /etc/orca-fleet/work-dev-1/ssh /etc/orca-fleet/work-dev-1/ssh.off`, then
   `scripts/up.sh -d orca-work-dev-1`.
   Expected: exits non-zero with `PREFLIGHT FAIL: missing secret directory /etc/orca-fleet/work-dev-1/ssh`
   and no `docker compose up` is run. Restore with `sudo mv .../ssh.off .../ssh`.
4. Outbound: from `orca-work-dev-1` reach another tailnet node the ACL allows (for example
   `docker compose exec orca-work-dev-1 curl -m 5 -sS http://<other-node>:6768`) to confirm
   kernel-mode networking (`TS_USERSPACE=false`) works for outbound connections.
5. Pairing: in the Orca IDE (Settings, Remote Orca Servers) pair with the printed link for
   `ts-<name>` (from a device allowed by the ACL); the server's logs show the link
   (`docker compose logs orca-<name>`).
