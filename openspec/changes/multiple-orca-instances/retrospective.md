# Retrospective: multiple-orca-instances

> Written: 2026-12-09 (after verify returned PASS WITH WARNINGS; the change is **not** archived and 8 tasks are still open)
> Commit range: `4322e40..7db3c04`
> Worktree: `.claude/worktrees/multiple-orca-instances` (branch `worktree-multiple-orca-instances`, not pushed)

> **Scope note**: this covers the offline half of the change. Live behavior (tailnet, IDE pairing, live bots) has not been observed, so claims below about it are about what was built and checked statically, not what works. Update this file with a forward-pointer once the live steps are run.

---

## 0. Evidence

- **Commit range**: `4322e40..7db3c04` (17 commits: 6 task commits, 5 fix commits, 5 tick/untick commits and the verify report)
- **Diff size**: +1634 / -16 lines across 31 files (28 files, +1476 outside `openspec/`)
- **Tasks done**: 13/21 (`grep -cE '^\s*- \[x\]' tasks.md`). The 8 open ones are 1.1, 3.3, 4.3, 5.3 and 6.1-6.4, all documented in `verify.md` §2.
- **Active hours**: about 40 minutes by commit timestamps (12:19 to 12:56). The sandbox clock may not be reliable, so treat this as rough.
- **Subagent dispatches**: 19 fresh agents (6 implementers, 6 task reviewers, 4 scoped re-reviews, 1 whole-branch review, 1 final fix wave, 1 final re-review), plus 4 resumes of an implementer for fix rounds (Tasks 2-5).
- **New external dependencies**: none in code. Pinned runtime artifacts: Orca server `v1.4.301`, Claude CLI `2.1.337`, `tailscale/tailscale:v1.106.4`, `debian:stable-slim`.
- **Bugs encountered post-merge**: n/a (not merged). Defects caught before merge: see §2.
- **OpenSpec validate state at archive**: pass (not yet archived; `verify.md` §1).
- **Test coverage signal**: no unit-test framework; 5 offline check scripts run by `scripts/check-all.sh` (5 passed, 0 failed, 0 skipped at `da716bb`). `check-acl.sh` covers 12 ACL cases.

Commit chain (chronological):

```
81e52f5 docs: record orca serve spike results
b93ba11 docs: tick task 1.2 (handoff-approval check)
6e0c596 feat: add golden image with secret and state checks
f0363a8 fix: make image check fail when docker run fails; add negative-test hook
f125c80 docs: tick tasks 2.1-2.3 (golden image)
c3f503d feat: compose fleet with tailscale sidecars and per-instance config
1a3f2df fix: secret ownership check, kernel-mode tailscale, orca-owned mountpoints, config-leak warnings
1737903 docs: tick tasks 3.1-3.6 (static verification; live checks are user-run)
b984e69 feat: tailscale ACL policy with embedded tier tests
08a14bc fix: use email as admin test src, add :22 deny tests, reject empty test entries
4564571 docs: tick task 4.1 (sidecar wiring)
af0ded2 feat: prod bot with whole-handoff approval flow
71d34d8 fix: tighten prod approval wording (exactness, binding, injection, reply channel)
598ebf9 docs: add acceptance runbook and offline check runner
c946639 fix: final review fixes (per-instance networks, health endpoint, tag files, mount-source checks, prod exception, docs)
da716bb docs: untick 3.3 (Claude config contents not yet provided per instance)
7db3c04 docs: add interim verify report (pass with warnings; live checks pending)
```

---

## 1. Wins

- [evidence: `c946639`, whole-branch review] The whole-branch review on the most capable model caught a real isolation hole that six per-task reviews missed. All sidecars shared one Docker bridge, so a work bot could reach a personal bot without touching Tailscale. The fix is one network per instance, plus `check-fleet.sh` assertions.
- [evidence: `f0363a8`] Per-task review caught a vacuously-passing check. `check-image.sh` passed when `docker run` itself failed. The fix added a canary and a per-scan sentinel, with negative proofs.
- [evidence: `1a3f2df`] Review caught three defects that would have broken the first live bring-up: root-owned secrets unreadable by uid 1000, Tailscale kernel mode never enabled (`TS_USERSPACE` defaults to userspace), and root-owned mountpoints under the `/home/orca` volume.
- [evidence: `71d34d8`] Review of the prod instruction file found an undefined "exactly `approve`", approval not bound to a specific handoff, and a reject-reply that the ACL would block. All were fixed in wording and in `scripts/check-prod-instructions.sh`.
- [evidence: `b984e69`, `08a14bc`] The ACL policy has a local evaluator (`scripts/check-acl.sh`) with RED, GREEN and drift runs. A mutated copy of the policy fails, and an undefined tag or group fails.
- [evidence: `verify.md` §2, §7; tasks.md] Agents did not perform security-sensitive live actions (root files, real tailnet keys, live ACL apply) and did not fabricate results. Results tables in `docs/acceptance.md` and `docs/prod-approval-test.md` are empty.
- [evidence: `.superpowers/sdd/plan/progress.md`, git-ignored] The ledger recorded every ruling and deferred minor, and was the source for the final review triage.

## 2. Misses

- 🔴 [blocking | evidence: `c946639`] The Docker-bridge bypass shipped through Tasks 3 and 4 and the per-task reviews. The tailnet ACL tests, `check-acl.sh` and the acceptance step 6.3 (`tailscale ping`) all passed while the hole was open. The plan's Review Focus did not list the container network as a separate isolation path.
- 🔴 [blocking | evidence: tasks.md, `verify.md` §2] 8 of 21 tasks are open. The change cannot be archived until the user runs the live steps and resolves two decisions (3.3 Claude config, the handoff transport).
- 🟡 [painful | evidence: plan.md Tasks 1, 3, 4, 5, 6] The plan did not separate steps an agent can run from steps that need the user's root access, tailnet key, IDE or live bots. I discovered this in the pre-flight scan and rewrote the dispatches as user-run steps. That cost six rulings and added scripts (`check-acl.sh`, `check-prod-instructions.sh`, `preflight.sh`, `up.sh`, `check-all.sh`) that the plan did not list.
- 🟡 [painful | evidence: `docs/spike-notes.md`, plan.md Task 2] The plan used `orca` and `orca serve` throughout, but the Linux CLI is `orca-ide`. It also left the install method open. The spike in Task 1 settled it, but the plan text was wrong from the start.
- 🟡 [painful | evidence: `docs/prod-approval.md` "Open decision", `design.md` D6] The design never said how a dev bot hands work to the prod bot. This blocks 5.3 and 6.4. Orca's only cross-server path is pairing, which gives a dev bot prod's runtime and lets it type a bare `approve`.
- 🟡 [painful | evidence: fix rounds in Tasks 2-5] Four of six tasks needed a fix round. The implementers' own self-review missed what reviewers found (vacuous checks, uid ownership, kernel mode, mountpoint ownership).
- 🟡 [painful | evidence: `tasks.md` 3.3, `c946639`] I ticked 3.1-3.6 on static evidence, then the final review showed 3.3 overclaimed (tags hard-coded in `compose.yaml`, no Claude config). I moved the tags and unticked 3.3. Ticking on static evidence invited this.
- 📌 [nit | evidence: Task 2 and 4 reports] Some fix reports gave result summaries without the literal commands, so the reviewers could not check the commands.
- 📌 [nit | evidence: `compose.yaml` healthcheck] The sidecar `/healthz` probe is based on checking the image for `wget` and on containerboot variable names, not on running a sidecar. The first `docker compose ps` is the real test.
- 📌 [nit | evidence: session] The worktree-isolated shell refused compound git and shell commands, so I split them into plain commands. `.claude/worktrees/` is not gitignored; I excluded it locally in `.git/info/exclude`.

## 3. Plan deviations

| Plan task | What changed | Why |
|-----------|--------------|-----|
| 1 Step 2 | IDE pairing not run; manual steps recorded in `docs/spike-notes.md`; 1.1 left open | Needs the user's GUI IDE |
| 1 / 2 | CLI is `orca-ide`; install from the pinned server tarball with sha256 check; Claude CLI via the official installer, not npm | Spike results; avoids Node |
| 2 Step 1 | The `*.pem` secret scan excludes `/etc/ssl/certs` and `/usr/share/ca-certificates` | Debian CA bundle ships `.pem` files |
| 2 | Entrypoint script requires `ORCA_PAIRING_ADDRESS`; `/home/orca/.claude`, `.ssh`, `worktrees` pre-created; uid pinned to 1000 | Per-instance pairing address; Docker would create root-owned mountpoints |
| 3 Steps 5-7 | Live `compose up`, sidecar-down and missing-secret tests became user-run; secrets root configurable (`ORCA_FLEET_SECRETS`, `FLEET_SECRETS_DIR`) | No root, no real Tailscale key |
| 3 | Added `scripts/preflight.sh` and `scripts/up.sh`; `TS_USERSPACE=false`; one network per sidecar; healthz healthcheck; tags moved to `instances/<name>/tailscale.env` | Review findings and the final review |
| 4 Steps 2, 4, 5, 6 | Live apply, drift test, `tailscale status` and `ping` became user-run; added a local evaluator `scripts/check-acl.sh`; admin group `group:orca-admins` with an email test source | No live tailnet; test source form is safer as an email |
| 5 Steps 2, 4 | Live cases (a)-(e) became user-run; added `check-prod-instructions.sh` and cases (f)-(j); handoff transport documented as an open decision | No live bots; review findings |
| 6 | Acceptance became a runbook (`docs/acceptance.md`), `scripts/check-all.sh` and `README.md`; no results recorded | Live run needs the user |

## 4. Skill / workflow compliance

| Skill                                            | Used |
|--------------------------------------------------|------|
| superpowers:brainstorming                        | ✓ (`brainstorm.md` exists from the planning session; not exercised in this apply session) |
| superpowers:writing-plans                        | ✓ (`plan.md` exists from the planning session; not exercised in this apply session) |
| superpowers:using-git-worktrees                  | ✓ (native `EnterWorktree`) |
| superpowers:subagent-driven-development          | ✓ |
| (transitive) superpowers:test-driven-development | ✓ for the check scripts (RED, GREEN, negative proofs); n/a for pure documentation tasks |
| (transitive) superpowers:requesting-code-review  | ✓ (per-task reviews, scoped re-reviews, whole-branch review) |
| superpowers:finishing-a-development-branch       | ✗ |

### Deliberately Skipped Skills

- **`superpowers:finishing-a-development-branch`**
  - **What was skipped**: the whole skill: no push, no PR, no archive.
  - **Why this cycle**: 8 tasks are open (`tasks.md`; `verify.md` §2 marks each as blocking archive), and verify returned PASS WITH WARNINGS with an explicit "do not archive" (`verify.md`, Overall Decision, commit `7db3c04`). The schema requires the PR to contain the complete archived cycle.
  - **How to prevent recurrence**: `scope-judgment rule`. When a plan includes steps only the user can run, split the change at planning time into an offline change and a live-acceptance change. The offline part can then reach archive and PR on its own.

## 5. Surprises

- The Linux CLI is `orca-ide`, not `orca`, and the host's `/usr/bin/orca` is the GNOME screen reader (`docs/spike-notes.md`; design risk list).
- The `tailscale/tailscale` container defaults to userspace networking, so adding `NET_ADMIN` and `/dev/net/tun` alone does nothing (`1a3f2df`).
- Docker creates nested mountpoints inside a named volume as root unless the image pre-creates them (`1a3f2df`).
- All services on one compose project share a default bridge, which routed around the tailnet ACL (`c946639`).
- Wiring `network_mode: service:ts-<name>` shares the sidecar's interfaces, so the Orca server also listens on the bridge address.
- A policy `tests` entry may not accept a group as `src`; I switched it to an email, and Tailscale's apply-time check is still the authority (`08a14bc`).
- `docker compose config` prints `env_file` secrets unless `--no-env-resolution` is given (`1a3f2df`, docs).

## 6. Promote candidates → long-term learning

- [ ] 🔴 **For isolation requirements, list every network path and test each one, not just the layer the spec names.**
  → **Promote to** project CLAUDE.md (`orca-cluster/CLAUDE.md`, a short "Isolation" note) and the plan template's Review Focus
  > **Why**: the tailnet ACL tests passed while the shared Docker bridge bypassed the wall; only the final whole-branch review found it (`c946639`).
  > **How to apply**: when writing a plan or reviewing any change with a "A must not reach B" requirement, enumerate the paths (tailnet, container networks, shared volumes, host mounts) and assign a check to each.

- [ ] 🟡 **When a plan contains steps only the user can run, mark them at planning time and split the change.**
  → **Promote to** schema (`superpowers-bridge` writing-plans / tasks instruction)
  > **Why**: this cycle's plan assumed root files, a tailnet key, an IDE and live bots; eight tasks stayed open and I rewrote six dispatches at pre-flight.
  > **How to apply**: during plan writing, tag each step "agent" or "user-run"; if any task is wholly user-run, put it in a separate acceptance change.

- [ ] 🟡 **Settle tool names, ports and install methods by spike before the plan text is written.**
  → **Promote to** schema (plan precondition) or memory (type: feedback)
  > **Why**: the plan said `orca`/`orca serve`; the real CLI is `orca-ide` and the install method was unknown until Task 1.
  > **How to apply**: if a task depends on a third-party CLI's name or flags, run the spike first and quote its output in the plan.

- [ ] 🟡 **Every check script needs a canary and at least one negative proof.**
  → **Promote to** memory (type: feedback)
  > **Why**: `check-image.sh` passed when `docker run` failed (`f0363a8`); the ACL evaluator and prod-instruction check only became trustworthy after mutated-copy runs.
  > **How to apply**: when writing a verification script, assert a known-good probe first, then show a deliberately broken input fails.

- [ ] 🟡 **Do not tick a task on static evidence when the spec describes live behavior; leave it open or split it.**
  → **Promote to** memory (type: feedback)
  > **Why**: 3.1-3.6 and 4.1 were ticked statically, and 3.3 turned out to overclaim (`da716bb`).
  > **How to apply**: before ticking, compare the task wording with the spec scenarios and the evidence type.

- [ ] 📌 **A worktree-isolated shell rejects compound git/bash commands.**
  → **One-off** (record only, do not promote)
  > **Why**: it only affects how commands are phrased in this harness; it does not generalize beyond this setup.

---

> **Update**: add a forward-pointer here after the live steps run, and carry the unchecked candidates above into the next retrospective.
