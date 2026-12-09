# Tailnet ACL policy

Your policy lives in `fleet/policy.hujson` (copied from `examples/policy.hujson` by `scripts/init-fleet.sh`; `fleet/` is git-ignored). It enforces the tier wall at the network layer on a single tailnet (design D2).

## Tags and tiers

| Tag | Tier | Instances (compose sidecar hostname) |
|---|---|---|
| `tag:orca-personal` | personal | `ts-personal-main` |
| `tag:orca-work-dev` | work-dev | `ts-work-dev-1` |
| `tag:orca-work-prod` | work-prod | `ts-work-prod-1` (added later) |

Orca listens on port 6768 (`ORCA_PORT`) inside each sidecar's network namespace.

Scope: the ACL governs only the tailnet path. The Docker path is closed separately: each
`ts-<name>` sidecar sits on its own bridge network in the generated `compose.yaml` (the `orca-*` services share
their sidecar's namespace and declare no networks), so one instance cannot reach another's
sidecar over Docker DNS. `scripts/check-fleet.sh` asserts this; see `docs/acceptance.md` 6.3
for the user-run checks.

Rules (default deny for everything else):

- `group:orca-admins` to every `tag:orca-*` node, all ports.
- `tag:orca-work-dev` to `tag:orca-work-prod` on port 6768 only.
- Personal and work are denied in both directions; prod does not call out to dev or personal.

Your devices are the `group:orca-admins` group (not `autogroup:member`), so only the listed logins get access even if other users join the tailnet. Edit the placeholder member `you@example.com` (marked REPLACE in the file) to your own login. This settles design open question 3.

## Per-instance auth keys

Each instance's key (`TS_AUTHKEY` in `<secrets>/<name>/ts.env`) must be created with exactly that instance's tag, matching `--advertise-tags` in `fleet/instances/<name>/tailscale.env`: in Settings > Keys > Generate auth key, pick "Tags" and choose the one tag, leave Reusable off, enable Pre-approved. A key with a different or missing tag makes the sidecar fail to join or join under the wrong tier. The admins group must own the tag (`tagOwners`), otherwise the key cannot be created.

## Applying the policy

Paste `fleet/policy.hujson` into the admin console at Access controls (https://login.tailscale.com/admin/acls/file) and Save. Tailscale evaluates the embedded `tests` block on every save and rejects the policy if any test fails. (Alternatively apply it through the policy-file API or GitOps; not set up here.)

## Local check

`scripts/check-acl.sh [file]` evaluates the `tests` block offline (bash, awk, jq; no network or credentials). It also fails on undefined tags or groups. It is a convenience subset of Tailscale semantics (tag/group/user/`autogroup:member` sources, `tag:port` destinations, default deny); Tailscale's own `tests` evaluation at apply time is authoritative, including for which `src` forms a test may use. The admin test uses the member's email (not the group) as `src` for that reason; keep it equal to the `group:orca-admins` member, and if your first apply rejects a test `src`, adjust it to the form Tailscale accepts. Run it before every apply.

## User-run verification

These steps touch your real tailnet and are not run by tooling.

1. Replace `you@example.com`, run `scripts/check-acl.sh --strict`; expect `OK`. (`--strict` fails while the placeholder remains; `scripts/up.sh` runs it too.)
2. Failing-policy check: in the admin console paste a copy of the policy with the `acls` block removed. Expected: Save is rejected because the accept tests fail. Do not keep this edit.
3. Paste the real policy and Save. Expected: accepted, all tests pass.
4. Drift check: add `{"action": "accept", "src": ["tag:orca-personal"], "dst": ["tag:orca-work-dev:*"]}` to `acls` and Save. Expected: rejected by the `tests` block (personal to work-dev must be denied). Revert the edit.
5. With the fleet up, from your device run `tailscale status`. Expected: `ts-personal-main` and `ts-work-dev-1` are listed, each tagged with its own tag in the admin console Machines page.
6. From the host: `docker compose exec ts-work-dev-1 tailscale ping ts-personal-main`. Expected: no route / timeout, no pong. Also expect `tailscale ping ts-work-prod-1` from dev to succeed once prod exists.

## Moving to separate tailnets later

Nothing in the image or compose file names a tailnet. To split work and personal into separate tailnets, change only each instance's `TS_AUTHKEY` (a key from the new tailnet) and, if you rename tiers, `--advertise-tags` in `fleet/instances/<name>/tailscale.env`; then recreate the sidecar and apply an equivalent policy (tags and `tagOwners`) in the new tailnet. Your IDE host must be able to join both tailnets (second `tailscaled`, node sharing, or two IDEs); see design D2.
