# Verification Report

**Change**: `add-docker-sidecar`
**Verified at**: 2026-12-10
**Verifier**: Claude (controller), after a whole-branch review (fable) and a scoped re-review of the fix wave (opus)

---

## 1. Structural Validation (`openspec validate --all --json`)

- [x] All items are `"valid": true`

**Result**:

```text
2 items, 2 passed, 0 failed (add-docker-sidecar, multiple-orca-instances)
```

---

## 2. Task Completion (`tasks.md`)

- [ ] All `- [ ]` have become `- [x]` (22 of 23 done)

**Incomplete tasks**:

| Task | Reason incomplete | Blocks archive? |
|---|---|---|
| 3.4 Stretch: narrow the AppArmor profile below `flags=(unconfined)` | Marked "Stretch" in tasks.md; deliberately skipped. The shipped profile is `userns,` plus unconfined, which the spike showed is sufficient. Documented in docs/docker.md and design.md D1 as an accepted risk | No |

---

## 3. Delta Spec Sync State

| Capability | Sync state | Notes |
|---|---|---|
| nested-docker | ✗ pending sync | `openspec/specs/` has no main spec yet; `openspec archive` syncs it |

---

## 4. Design / Specs Coherence Spot Check

| Sampled item | design description | specs counterpart | Gap |
|---|---|---|---|
| Daemon API on loopback | D3: loopback `-H` plus rootlesskit `-p 127.0.0.1:2375`, spike result recorded | "Daemon API on loopback" | none; verified live, tailnet probe refused |
| Inner ports default to loopback | D3: `--ip` plus `--default-network-opt ...host_binding_ipv4=127.0.0.1` | "Inner ports default to loopback" | Found in final review (user-defined networks bound 0.0.0.0), fixed in d10b651 and verified live |
| AppArmor prerequisite | D4: profile check, docker-probe fallback | "AppArmor prerequisite" | up.sh refusal on a fresh host fixed in 01d0c66 |
| Opt-in per instance / rollback | D2: docker.env opt-in | "Opt-in per instance" | Rollback left an orphan dind; fixed in 01d0c66 (`remove-dind-orphans.sh`) |

**Drift warnings** (non-blocking): none after the fix wave. The spec text itself was not changed.

---

## 5. Implementation Signal

- [x] No unstaged tracked files in the worktree (only the untracked change dir, committed with the archive)
- [ ] Commits are not pushed (all 18 are local on `master`; the PR is the last step)

**Commit range**: `2a2837d..bdbda01` (18 commits, 24 files, +1059/-19)

Checks: `scripts/check-all.sh` 11/11, also with `FLEET_DIR` set. Live: hello-world, Postgres on localhost, data persists across `dind-work` recreate, `:2375`/`:5432` refused from the tailnet (control `:6768` connects), `scripts/update.sh` left `personal` byte-identical.

---

## 6. Front-Door Routing Leak Detector

- [x] No files in `docs/superpowers/specs/`

---

## 7. Deferred Manual Dogfood vs Automated Test Equivalence

plan.md has no `[~]` rows. Not applicable.

---

## Overall Decision

- [ ] ✅ PASS
- [x] ⚠️ PASS WITH WARNINGS — task 3.4 is an unticked stretch; four re-review minors are parked (see retrospective): the `working_dir` label filter in `remove-dind-orphans.sh` is not covered by a test, `docker ps` errors are swallowed there, it filters on working dir not project name, and `check-fleet` does not reject the `--default-network-opt=...` equals form.
- [ ] ❌ FAIL

**Next step**: write the retrospective, archive, then finish the branch (ask before push/merge).
