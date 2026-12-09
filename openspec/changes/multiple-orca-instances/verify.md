# Verification Report

**Change**: `multiple-orca-instances`
**Verified at**: `2026-12-09 12:56`
**Verifier**: Claude (Sonnet 5.5), interim run on the apply branch before the live steps; re-run after they are done

---

## 1. Structural Validation (`openspec validate --all --json`)

- [x] All items are `"valid": true`

**Result**:

```text
items: 1 (change multiple-orca-instances), passed 1, failed 0
no main specs exist yet under openspec/specs (spec items: 0)
```

| Item | Type | Issues |
|---|---|---|
| none | none | none |

---

## 2. Task Completion (`tasks.md`)

- [ ] All `- [ ]` have become `- [x]`

13 of 21 are ticked. Tasks 3.1, 3.2, 3.4-3.6, 4.1 and 4.2 are ticked on **static evidence only**: `docker compose config` assertions in `scripts/check-fleet.sh`, and a local ACL evaluator in `scripts/check-acl.sh`. They have not been run against a live fleet or a live tailnet.

**Incomplete tasks**:

| Task | Reason incomplete | Blocks archive? |
|---|---|---|
| 1.1 Pair one IDE with two servers | Needs the user's GUI IDE. Steps are in `docs/spike-notes.md`. Decides design D7. | Yes |
| 3.3 Per-instance config in `instances/<name>/` | Tags are in `instances/<name>/tailscale.env` and `CLAUDE.md` exists, but no per-instance Claude config contents are provided. Needs a decision: provide them, or narrow the task and spec wording. | Yes |
| 4.3 Apply the policy, verify nodes appear under their own tags | Live apply to the user's tailnet. Manual (`docs/acl.md`). Needs the `you@example.com` placeholder replaced. | Yes |
| 5.3 Test the approval flow | Needs live bots, and a decision on the dev-to-prod handoff transport (`docs/prod-approval.md`, "Open decision"). | Yes |
| 6.1 Two instances start from the same image, on the tailnet under their own tags | Live bring-up needs root-owned `/etc/orca-fleet` files and real Tailscale auth keys (`docs/acceptance.md`). | Yes |
| 6.2 IDE pairs with both, sessions use each instance's own keys and Claude config | Live; needs the IDE. | Yes |
| 6.3 ACL checks (work to personal denied, personal to work denied, dev to prod allowed) | Live; also covers the Docker-bridge isolation check. | Yes |
| 6.4 Handoff to the prod bot waits for `approve` | Live, blocked on the handoff-transport decision. | Yes |

---

## 3. Delta Spec Sync State

No main specs exist yet (`openspec/specs/` is absent), so nothing is synced.

| Capability | Sync state | Notes |
|---|---|---|
| fleet-instances | ✗ pending sync | `openspec archive` creates it |
| golden-image | ✗ pending sync | same |
| prod-handoff-approval | ✗ pending sync | same |
| tailnet-isolation | ✗ pending sync | same |

---

## 4. Design / Specs Coherence Spot Check

| Sampled item | design description | specs counterpart | Gap |
|---|---|---|---|
| D1 sidecar per instance | `network_mode: service:ts-<name>`, tagged key | tailnet-isolation: one node per instance under its own tag | none. A final review found all sidecars shared one Docker bridge (the bridge path bypassed the ACL); fixed with one network per instance, and `check-fleet.sh` asserts it |
| D2 one tailnet, tag ACLs | work and personal denied both ways, dev to prod allowed | tailnet-isolation scenarios | none for the policy itself; tested with the local evaluator, Tailscale's own `tests` check at apply time is still pending (4.3) |
| D3 golden image | no secrets, identity or state | golden-image | none; `scripts/check-image.sh` and `check-volumes.sh` pass |
| D4 secrets as host files mounted read-only | `/etc/orca-fleet/<name>/`, 600, read-only | fleet-instances "Secrets mounted read-only" | `ssh/` is a read-only bind mount, but `tokens.env` and `TS_AUTHKEY` are passed via `env_file`, so they become container environment variables (documented in `docs/host-secrets.md`) |
| D5 identity is a credentials choice; non-secret config in `instances/<name>/` | tags, Claude config contents, `CLAUDE.md` | fleet-instances "Instance config is separate" | Claude config contents are not provided (task 3.3) |
| D6 prod approval is agent behavior | summarize, wait, act only on the user's exact `approve`; reject notifies the sender | prod-handoff-approval | The reject reply goes back on the inbound connection because the ACL denies prod to dev. How a handoff reaches prod is still undecided. |
| D7 one IDE pairs with many servers | Settings, Remote Orca Servers | none stated | unverified (task 1.1) |

**Drift warnings** (non-blocking):

- The D4 mounted-read-only wording does not hold for `env_file` secrets. This is a documented deviation.
- design.md D6 says nothing about the handoff transport. It is recorded as an open decision in `docs/prod-approval.md`.
- Deferred minors from the task and final reviews are listed in `.superpowers/sdd/plan/progress.md` (git-ignored scratch). The notable ones: the bridge-reachability curl in `docs/acceptance.md` goes by hostname and could false-fail if MagicDNS resolves it; preflight needs the runner to be able to read `ssh/`; the Dockerfile installer script and the Orca checksum file are not independently pinned.

---

## 5. Implementation Signal

- [x] No unstaged files in the worktree (checked before this file was written)
- [ ] All relevant commits have been pushed (none pushed; the branch is local)

**Commit range**: `4322e40..da716bb` (16 commits) on `worktree-multiple-orca-instances`.

Offline checks, re-run at `da716bb`:

```text
scripts/check-all.sh: 5 passed, 0 failed, 0 skipped, RESULT: OK
(check-acl, check-prod-instructions, check-fleet with a fixture secrets dir, check-image, check-volumes)
```

---

## 6. Front-Door Routing Leak Detector (warning, non-blocking)

```bash
ls docs/superpowers/specs/*.md 2>/dev/null
```

- [x] No files

| File | Content already captured into the change? | Suggested action |
|---|---|---|
| none | n/a | n/a |

---

## 7. Deferred Manual Dogfood vs Automated Test Equivalence

plan.md has no `[~]` rows. The live checks were deferred through tasks.md and the docs rather than marked `[~]`, so they are listed here for the gap analysis.

| Deferred live check | Equivalent automated test | Coverage assessment | Real gap? |
|---|---|---|---|
| `docker compose up` of the fleet; sidecars healthy; sidecar-down and missing-secret behavior (3.x, 6.1) | `check-fleet.sh` (compose model assertions), `preflight.sh` and `up.sh` refusal tests with a fixture | Static model only: networks, `network_mode`, mounts, env_file, tags. The `/healthz` endpoint, TUN/kernel mode and the nested mounts under `/home/orca` are not exercised. | ✅ Real gap |
| Live ACL apply and `tailscale ping` denial and allow (4.3, 6.3) | `check-acl.sh` local evaluator over the policy `tests` block | Subset semantics only; Tailscale's own `tests` evaluation and whether an email is accepted as a test source are untested | ✅ Real gap |
| Docker-bridge isolation between instances (6.3) | `check-fleet.sh` asserts one network per sidecar and none shared | Configuration only, no traffic | ✅ Real gap |
| IDE pairs with two servers (1.1, 6.2) | none | n/a | ✅ Real gap |
| Prod approval flow, cases (a)-(j) (5.3, 6.4) | `check-prod-instructions.sh` | Substring checks that the instruction text has each rule. It cannot show the agent behaves that way. The handoff transport is undecided. | ✅ Real gap |
| Read-only secret writes fail; per-instance GitHub identity (6.2) | `:ro` assertions in `check-fleet.sh` | Config only | ✅ Real gap |

Each gap has a user-run procedure in `docs/acceptance.md`, `docs/host-secrets.md`, `docs/acl.md` or `docs/prod-approval-test.md`, with empty results tables. These items go in the retrospective Misses with a follow-up plan.

---

## Overall Decision

- [ ] ✅ PASS — may proceed to finishing-a-development-branch and archive
- [x] ⚠️ PASS WITH WARNINGS — the offline implementation is consistent with specs, design and tasks; the caveats are below
- [ ] ❌ FAIL — fix the failing artifact, then re-run verify

Caveats: 8 tasks are open and live behavior has not been observed. Do not archive until they are resolved, or until the user explicitly accepts them as deferred follow-ups. The tasks the user must resolve are 1.1, 3.3, 4.3, 5.3 and 6.1-6.4.

**Next step**:

1. Decide task 3.3 (provide per-instance Claude config, or narrow the task and spec).
2. Decide the dev-to-prod handoff transport.
3. Replace the `you@example.com` placeholder in `tailscale/policy.hujson`.
4. Run the user-run steps and fill the results tables in `docs/acceptance.md` and `docs/prod-approval-test.md`.
5. Tick the matching boxes, re-run verify, then write the retrospective and archive.
