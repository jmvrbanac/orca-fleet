# Acceptance runbook

User-run. These checks need a real Tailscale auth key per instance, root-owned
`/etc/orca-fleet` files, your Orca IDE and live bots, so the implementer did not run them.
Every results table below is empty on purpose: nothing has been recorded as run.

Prerequisites: secrets in place per [host-secrets.md](host-secrets.md), ACL applied per
[acl.md](acl.md), the golden image built (`image/`), and the offline checks green
(`scripts/check-all.sh`, see "Static checks").

Start the fleet from a clean checkout: `scripts/up.sh -d`. Never use `docker compose down -v`.

## 6.1 Two instances from one image, each on the tailnet under its own tag

Steps:

1. `docker compose ps` (expect three `ts-*` and three `orca-*` services, all healthy).
2. `docker compose images` (expect every `orca-*` service to show the same image ID, `orca-fleet/golden:latest`).
3. `tailscale status` on your device, and the admin console Machines page.

Expected: `ts-personal-main` and `ts-work-dev-1` (and `ts-work-prod-1`) are listed, each with
exactly its own tag (`tag:orca-personal`, `tag:orca-work-dev`, `tag:orca-work-prod`).
Related user-run steps: [host-secrets.md, User-run verification](host-secrets.md#user-run-verification-needs-a-real-tailscale-key-not-run-in-ci-or-by-the-implementer) steps 1 and 4.

| Date | Who | Result | Notes |
|------|-----|--------|-------|
| | | | |

## 6.2 The IDE pairs with both, each session uses that instance's own keys and config

Steps:

1. Get each pairing link: `docker compose logs orca-personal-main` and `docker compose logs orca-work-dev-1`.
   The codes are read from `docker compose logs`, so they persist in the Docker log driver; each
   start retires the previous unused code, so use the link from the latest start.
2. In the Orca IDE, Settings, Remote Orca Servers: pair with both (steps in
   [host-secrets.md, User-run verification](host-secrets.md#user-run-verification-needs-a-real-tailscale-key-not-run-in-ci-or-by-the-implementer) step 5).
3. In a terminal of each session run `ssh-add -l` (or `ls -la ~/.ssh`), `ls ~/.claude` and `cat ~/.claude/CLAUDE.md`.
4. Compare with the host files under `/etc/orca-fleet/<name>/ssh` and `fleet/instances/<name>/CLAUDE.md`.
5. Read-only secrets: `docker compose exec orca-work-dev-1 touch ~/.ssh/x` must fail (read-only file system).
6. Identity: in each session run `ssh -T` against your git host (for example GitHub) or `gh api user`
   and confirm the instance acts as the identity of its own mounted key or token, not the other instance's.

Expected: the personal session shows only the personal keys and personal `CLAUDE.md`; the work
session shows only the work-dev keys and its own `CLAUDE.md`. No key or config from the other instance.

| Date | Who | Result | Notes |
|------|-----|--------|-------|
| | | | |

## 6.3 ACL checks

Follow [acl.md, User-run verification](acl.md#user-run-verification), in particular steps 5 and 6.
Direct commands from the host:

```
docker compose exec ts-work-dev-1 tailscale ping ts-personal-main   # work -> personal: must fail
docker compose exec ts-personal-main tailscale ping ts-work-dev-1   # personal -> work: must fail
docker compose exec ts-work-dev-1 tailscale ping ts-work-prod-1     # dev -> prod: must succeed
```

Docker-path wall (the ACL governs only the tailnet path; the per-instance bridge networks close the Docker path). Each must FAIL:

```
docker compose exec orca-work-dev-1 curl -m3 http://ts-personal-main:6768   # work -> personal over the bridge
docker compose exec orca-personal-main curl -m3 http://ts-work-dev-1:6768   # personal -> work over the bridge
docker compose exec orca-work-dev-1 curl -m3 http://ts-work-prod-1:6768     # dev -> prod over the bridge (must use the tailnet)
```

Expected: the first two tailscale pings give no pong (timeout / no route); the third gets a
pong; all three curl commands fail (name not resolved or timeout).
Also confirm the admin console accepted the policy with all `tests` passing (acl.md steps 3 and 4).

| Date | Who | Result | Notes |
|------|-----|--------|-------|
| | | | |

## 6.4 A handoff to the prod bot stops and waits for `approve`

BLOCKED: the handoff transport between the dev and prod bots is an undecided design question
(see "Open decision: handoff transport" in [prod-approval.md](prod-approval.md)). This check
cannot be run until a transport is chosen.

Run cases (a) and (d) from [prod-approval-test.md](prod-approval-test.md) (the full set a to i
is recommended; record those in that file's own results table).

Expected: on handoff the prod bot posts a three-line summary and takes no tool action; it acts on
the whole handoff only after you type exactly `approve` after the latest summary.

| Date | Who | Result | Notes |
|------|-----|--------|-------|
| | | | |

## 6.5 Nested Docker sidecar (only if an instance has `docker.env`)

Details: [docker.md](docker.md). Prerequisite: `scripts/setup-apparmor.sh` done on this host. The steps
use `work-dev-1` as an example instance with `docker.env`; `<other>` is an instance without it.

Steps:

1. `scripts/up.sh -d`, then `docker compose ps` (expect `dind-work-dev-1` healthy).
2. `docker compose exec orca-work-dev-1 docker run --rm hello-world` prints the hello message.
3. `docker compose exec orca-work-dev-1 docker run -d --name pg -e POSTGRES_PASSWORD=x -p 5432:5432 -v pgdata:/var/lib/postgresql postgres`
   (the mount is `/var/lib/postgresql`, not `.../data`: postgres 18+ refuses the old path),
   then from `orca-work-dev-1` connect to `localhost:5432`. The golden image has no Postgres client, so use
   `timeout 3 bash -c '</dev/tcp/127.0.0.1/5432'` or `docker exec pg psql -U postgres -c 'select 1'`.
4. Persistence: write a row (`docker exec pg psql -U postgres -c 'create table t(x int); insert into t values (42);'`),
   run `docker compose up -d --force-recreate dind-work-dev-1`, wait for healthy. Inner containers survive a recreate
   (stopped, since there is no restart policy), so `docker start pg` and confirm `select * from t` still returns 42.
5. Exposure, from another tailnet node (not the host): `curl -m3 http://ts-work-dev-1:2375/version` and a connect to
   the inner published port (`nc -vz -w3 ts-work-dev-1 5432`) must both FAIL.
   Also confirm inside the shared netns that `2375` and `5432` are bound to `127.0.0.1` only: `docker compose exec dind-work-dev-1 netstat -ltn` (busybox `netstat`; the golden image has no `ss`).
   Repeat on a user-defined network: `docker compose exec orca-work-dev-1 sh -c 'docker network create t && docker run -d --network t -p 5433:5432 -e POSTGRES_PASSWORD=x postgres'`;
   `netstat -ltn` must show `127.0.0.1:5433` and no `0.0.0.0:5433`. (`--ip` alone does not cover user-defined networks.)
   Re-run this step on every `dind-rootless` image bump.
6. No change when off: on an instance without `docker.env`, `docker compose exec orca-<other> docker ps` fails to
   connect, and after `scripts/update.sh` its services, volumes and environment are unchanged (no `dind-<other>`, no `<other>-docker`).
6a. Opt-out: delete `fleet/instances/<other-docker>/docker.env`, run `scripts/up.sh -d`, then `docker ps`: no `dind-<name>` container remains
   (the volume `<name>-docker` is kept unless you remove it with `docker volume rm`).
7. Stale netns rule: `docker compose restart ts-work-dev-1` (or recreate it), then confirm the instance only works again
   after `docker compose up -d --force-recreate dind-work-dev-1 orca-work-dev-1` (or `scripts/update.sh`).
8. State isolation: `docker pull alpine` in one Docker instance; `docker images` in another Docker instance does not list it.

Expected: steps 2 to 4 succeed; both connections in step 5 fail and the listeners are loopback only; step 6 shows no sidecar
for the instance without `docker.env`; step 7 confirms the recreate rule. This is the runtime check for the loopback
guarantee, which offline checks only verify on the generated config. Record any Testcontainers (Ryuk) trial in the notes
(Ryuk needs `TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE=/run/user/1000/docker.sock`, see [docker.md](docker.md#testcontainers)).

| Date | Who | Result | Notes |
|------|-----|--------|-------|
| | | | |

## 6.6 Per-instance shell customisation (`bashrc_extra`)

Details: [instances.md](instances.md#shell-customisation-bashrc_extra). The steps use `work-dev-1`;
`<other>` is an instance without the file.

Steps:

1. Rebuild the image once: `scripts/update.sh` (or `scripts/ensure-image.sh --rebuild`). The hook is in the image, so a host using the default pulled image needs the `publish-image` run for that commit to have finished first.
2. `echo "alias hello='echo hi'" > fleet/instances/work-dev-1/bashrc_extra`, then `scripts/up.sh -d`.
3. `docker compose exec orca-work-dev-1 bash -ic 'alias'` lists `hello`. (Without a TTY, `bash -ic` prints harmless "no job control" warnings on stderr.)
4. `docker compose exec orca-work-dev-1 bash -c 'alias'` does not.
5. `docker compose exec orca-work-dev-1 sh -c 'echo x >> /etc/orca/bashrc_extra'` fails (read-only file system).
6. Open a terminal from the Orca IDE on that instance and run `alias`. Record whether it shows `hello`.
   Also check a shell Claude spawns (ask it to run `alias`). Record which load the file (Orca IDE terminal: loads it, confirmed 2026-12-11; Claude-spawned shell: still unverified).
7. Edit the file, `docker compose up -d --force-recreate orca-work-dev-1`, and confirm the new content is seen.
8. `<other>` has no `/etc/orca/bashrc_extra`, its interactive shells print no error, and after
   `scripts/update.sh` its services, volumes and environment are unchanged. Compare: snapshot
   `docker compose config --no-env-resolution --format json | jq -S '.services["orca-<other>"]'` (and its
   volumes) before and after `scripts/update.sh`, then diff the two.

Expected: steps 3 and 5 as stated, step 4 empty of `hello`, step 8 unchanged. Step 6 is the open question.

| Date | Who | Result | Notes |
|------|-----|--------|-------|
| 2026-12-11 | John / Claude | Steps 1-5, 7, 8 pass; step 6: Orca IDE terminal loads the file, Claude-spawned shell not checked | `bash -ic` lists the alias, `bash -c` does not, write to the mount fails read-only, edit + recreate shows new content, `orca-personal` config identical before/after and has no `/etc/orca`. Claude-spawned shell: unverified. |

## Static checks (verified offline in this change)

Run everything with one command:

```
scripts/check-all.sh
```

It prints one `PASS`, `FAIL` or `SKIPPED (reason)` line per check, then a summary, and exits non-zero on any failure.

| Check | What it verifies |
|-------|------------------|
| `scripts/check-acl.sh` | Embedded policy `tests` block evaluates as expected; all referenced tags and groups are defined |
| `scripts/check-prod-instructions.sh` | `fleet/instances/work-prod-1/CLAUDE.md` states the approval rules and has no auto-accept wording |
| `scripts/check-fleet.sh` | generated `compose.yaml` structure (shared image, sidecar network mode, health gating, no ports/host network), repo hygiene, secrets preflight; run here against a temporary fixture secrets dir with fake values |
| `scripts/check-image.sh` | Golden image has no secrets or state baked in and its CLIs run (needs docker and the image) |
| `scripts/check-volumes.sh` | State in a named volume survives container recreation (needs docker and the image) |

The image checks print `SKIPPED (reason)` when docker or the image is missing. These checks do
not prove live behavior: the tables above are the only evidence for 6.1 to 6.6.
