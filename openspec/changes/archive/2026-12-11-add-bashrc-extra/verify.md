# Verification Report

**Change**: `add-bashrc-extra`
**Verified at**: `2026-12-11 08:30`
**Verifier**: Claude (Sonnet 5.5), plus an independent final review by a fresh Opus subagent

---

## 1. Structural Validation (`openspec validate --all --json`)

- [x] All items are `"valid": true`

**Result**:

```text
totals: 3 items, 3 passed, 0 failed (2 changes, 1 spec)
```

| Item | Type | Issues |
|---|---|---|
| — | — | — |

---

## 2. Task Completion (`tasks.md`)

- [x] All `- [ ]` have become `- [x]` (10/10)

**Incomplete tasks**: none.

---

## 3. Delta Spec Sync State

| Capability | Sync state | Notes |
|---|---|---|
| instance-shell-customization | ✗ pending sync | New capability. `openspec archive` creates the main spec; the Purpose placeholder is fixed afterwards. |

---

## 4. Design / Specs Coherence Spot Check

| Sampled item | design description | specs counterpart | Gap |
|---|---|---|---|
| Mount at /etc/orca/bashrc_extra, read-only, orca-* only | D2 | "The file is read-only inside the container"; "Opt-in per-instance shell file" | none. Code: `scripts/gen-compose.sh`; guarded by `check-fleet.sh` and `check-gen-bashrc.sh` mutations |
| Hook in /etc/bash.bashrc, not ~/.bashrc | D1 | "Works on an existing home volume" | none. `image/Dockerfile`; `check-image.sh` scan 7 (anchored line + behavioural alias probe) |
| Mount emitted only when file exists, no-file output byte-identical | D3 | "Instance without bashrc_extra" | none. Golden-file compare in `check-gen-bashrc.sh` |
| Non-regular file rejected | D3 | "bashrc_extra is not a regular file" | none. Directory and dangling symlink both rejected with a named error |

**Drift warnings** (non-blocking):

- The `if [ -r ... ]` hook form (plan) replaced the design's `[ -r ] && .` form. Same behaviour, and the hook returns 0 when the file is absent (ledger ruling).
- `bashrc_extra` cannot override anything the stock `~/.bashrc` also sets (`PS1`, `HISTSIZE`, `alias ls`), because `/etc/bash.bashrc` runs first. The final review found this (the docs example set `PS1`). Now documented as a limit and the example replaced. A symlinked file is also documented as not supported.

---

## 5. Implementation Signal

- [x] No unstaged files in the worktree (only this change directory, committed at archive)
- [ ] All relevant commits have been pushed: 2 commits are local (`2c90cae`, `2293d8b`); pushing needs the user's go-ahead.

**Commit range**: `409a04a..2293d8b` (11 commits, 13 files, +328 / -9 outside `openspec/`)

---

## 6. Front-Door Routing Leak Detector

- [x] No files: `docs/superpowers/specs/` does not exist.

---

## 7. Deferred Manual Dogfood vs Automated Test Equivalence

plan.md has no `[~]` rows. Live acceptance (6.6) was run in full except step 6 (see below).

| Deferred dogfood | Equivalent automated test | Coverage assessment | Real gap? |
|---|---|---|---|
| 6.6 step 6: Orca IDE terminal and Claude-spawned shells load the file | none possible offline | Not covered; recorded as unverified in `docs/instances.md` and the 6.6 results table | ✅ open question, tracked in the retrospective |

---

## Evidence

- `scripts/check-all.sh`: 12 passed, 0 failed, 0 skipped (image checks ran against the rebuilt image).
- CI on `30c8a03`: `offline-checks` and the new `image-checks` job both green.
- Live acceptance 6.6 (steps 1 to 5, 7, 8): `bash -ic` lists the alias, `bash -c` does not, the write to the mount fails read-only, an edit plus recreate shows the new content, `orca-personal` config is identical before and after and has no `/etc/orca`.
- Final whole-branch review: 0 Critical, 1 Important (PS1 override, docs; fixed), 4 Minor (3 fixed in `2293d8b`; the symlink and rollback-order notes are documented rather than enforced).

## Overall Decision

- [ ] ✅ PASS
- [x] ⚠️ PASS WITH WARNINGS — may proceed, with caveats: Orca-IDE and Claude-spawned shells are unverified, the symlink case is documented not enforced, and two commits are not yet pushed.
- [ ] ❌ FAIL

**Next step**: write the retrospective, archive, then ask to push.
