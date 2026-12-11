# Retrospective: add-bashrc-extra

> Written: 2026-12-11 (after verify passed)
> Commit range: `409a04a..2293d8b`
> Worktree: master, worked in place

---

## 0. Evidence

- **Commit range**: `409a04a..2293d8b` (11 commits)
- **Diff size**: +328 / -9 lines across 13 files (excluding `openspec/`)
- **Tasks done**: 10/10
- **Active hours**: about 3 (estimate)
- **Subagent dispatches**: 4 implementers, 4 task reviews, 1 minor-fix wave, 1 final review
- **New external dependencies**: none
- **Bugs encountered post-merge**: 1 (update.sh ran image checks against the stale image before rebuilding; fixed in `932f49c`)
- **OpenSpec validate state at archive**: pass (3/3)
- **Test coverage signal**: `check-all.sh` 12/12 passed; new `check-gen-bashrc.sh` with 7 mutation cases

Commit chain (chronological):

```
048075e docs: git identity needs name and email in tokens.env
731d99e feat: source an optional per-instance bashrc_extra from /etc/bash.bashrc
5303521 feat: generator mounts an optional per-instance bashrc_extra read-only
4ecf474 feat: check-fleet guards the bashrc_extra mount
2da378d docs: bashrc_extra shell customisation
d63aa77 test: harden bashrc_extra checks
480f684 docs: bashrc_extra intro, terminals wording, acceptance 6.6 detail
932f49c fix: update.sh checks the image after rebuilding it, not before
30c8a03 ci: build the image and run the image checks when image files change, and weekly
2c90cae docs: record bashrc_extra live acceptance (6.6)
2293d8b fix: final review findings (bashrc_extra docs limits, anchored hook check)
```

---

## 1. Wins

- [evidence: `check-gen-bashrc.sh`] Mutation tests (writable mount, wrong service, wrong source, duplicate target) pin the guard rails, and the no-file output is byte-identical to a golden file.
- [evidence: final review] A fresh reviewer found the `PS1` ordering problem, which no scenario test covered because it only used a new alias name.
- [evidence: `30c8a03`] The CI gap (image never built in CI) was spotted from a plain question and closed the same session; the job ran green.

## 2. Misses

- 🟡 [painful | evidence: `932f49c`] `update.sh` checked the image before rebuilding it, so any new image assertion blocked the very update that would fix it. Hit on first real use.
- 🟡 [painful | evidence: final review] The docs example set `PS1`, which the stock `~/.bashrc` overrides. The design reasoned about the home-volume shadowing but not about load order against `~/.bashrc`.
- 📌 [nit | evidence: final review] The first hook check accepted a commented-out hook line; now anchored.

## 3. Plan deviations

| Plan task | What changed | Why |
|-----------|--------------|-----|
| 1 | `if` hook form instead of the design's `[ -r ] && .` | returns 0 when the file is absent; same behaviour |
| 5 | Image rebuild done by the user's `update.sh` run, with the update fix as an extra commit | the stale-image ordering bug blocked it |
| — | CI image job added | not in the change's scope; requested by the user mid-change |

## 4. Skill / workflow compliance

| Skill                                            | Used |
|--------------------------------------------------|------|
| superpowers:brainstorming                        | ✓ |
| superpowers:writing-plans                        | ✓ |
| superpowers:using-git-worktrees                  | ✗ (see below) |
| superpowers:subagent-driven-development          | ✓ |
| (transitive) superpowers:test-driven-development | ✓ |
| (transitive) superpowers:requesting-code-review  | ✓ |
| superpowers:finishing-a-development-branch       | ✓ |

### Deliberately Skipped Skills

- **`superpowers:using-git-worktrees`**
  - **What was skipped**: creating an isolated worktree.
  - **Why this cycle**: the user chose "work in place on master" when asked at the start of the Docker change, and kept that for this one (`master` is the only branch used).
  - **How to prevent recurrence**: `one-off` — an explicit user choice, not a schema gap.

## 5. Surprises

- Debian's skel `~/.bashrc` is copied into the home volume and overrides `/etc/bash.bashrc` settings such as `PS1`.
- An orchestration script's offline step could not check an image that did not exist yet in the new form.

## 6. Promote candidates → long-term learning

- [ ] 🟡 **When a check needs an artifact the same script builds, run it after the build** → **Promote to** one-off
  > **Why**: `update.sh` ran `check-image.sh` before rebuilding.
  > **How to apply**: any script that both builds and checks an artifact.

- [ ] 🟡 **Test shell customisation with names the stock dotfiles also set** → **Promote to** one-off
  > **Why**: an alias with a new name hid that `PS1` and `alias ls` are overridden.
  > **How to apply**: next change that touches shell init.
