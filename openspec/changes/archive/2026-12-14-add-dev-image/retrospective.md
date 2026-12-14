# Retrospective: add-dev-image

> Written: 2026-12-14 (after verify passed with warnings)
> Commit range: `5f2ff34..93d2d81`
> Worktree: none, worked in place on branch `add-dev-image` (see §4)

---

## 0. Evidence

- **Commit range**: `5f2ff34..93d2d81` (20 commits, including the artifact commit and the verify commit)
- **Diff size**: +1129 / -23 lines across 25 files (+608 / -23 across 16 files outside `openspec/`)
- **Tasks done**: 12/12 (`tasks.md`); 8 plan tasks
- **Active hours**: about 8 (2026-12-13 22:54 to 2026-12-14 07:09 by commit time)
- **Subagent dispatches**: 8 implementers, 5 task reviewers, 1 final reviewer, 1 final fix agent, 1 scoped re-review; resumed implementers for 4 fix rounds
- **New external dependencies**: none in the repo. The dev image downloads Go 1.27.5 (BSD), rustup-init 1.29.3 (MIT/Apache-2.0) with Rust 1.100.1, pyenv v2.9.0 (MIT) with CPython 3.15.3, all pinned and checksum-verified where a checksum is published; Debian `nodejs`/`npm`
- **Bugs encountered post-merge**: not merged yet; 0 known
- **OpenSpec validate state at archive**: pass (`openspec validate --all`, 4/4)
- **Test coverage signal**: `scripts/check-all.sh` 14 passed / 0 failed; new offline test `check-gen-image.sh`; extended `check-ensure-image.sh`, `check-update.sh`; real-image runs of `check-image.sh` and `check-volumes.sh` on `orca-fleet/dev:latest` (amd64 only)

Commit chain (chronological):

```
cd8be9f docs: openspec change add-dev-image (proposal, design, specs, tasks, plan)
bec2662 feat: per-instance image file in gen-compose
2511ca9 feat: check-fleet understands per-instance images
9a4731d feat: ensure-image provisions every image in use
0e7a70c feat: update.sh checks every image in use
2ff6bb3 fix: update.sh check steps fail when no image resolves
09e6532 feat: dev image with Go, Rust, pyenv and npm
5a9a4e4 fix: strip public test-fixture keys from the dev image
1ce3060 fix: keep pip's CA bundle and add cargo-fmt in the dev image
118212d fix: drop Go platform_root test keys from the dev image
cc52166 feat: check-image allows pip's vendored CA bundle
bb52b14 feat: check-image verifies the dev tools
b0cf381 ci: build, check and publish the dev image
54da3a0 docs: dev image and per-instance image selection
7d0a761 fix: check-fleet honors ORCA_IMAGE from .env
b44b4d4 fix: dev image tools on PATH in login shells
fa9bc3d test: ensure-image --rebuild re-fetches the dev image
39b187c docs: dev image visibility, size and ORCA_IMAGE handling
37cda13 docs: tick add-dev-image tasks
93d2d81 docs: verify add-dev-image
```

---

## 1. Wins

- [evidence: `scripts/check-gen-image.sh`, golden compare] The "byte-identical without an `image` file" guarantee is enforced by a test, not by inspection, and the real fleet's output was also compared against the pre-change `gen-compose.sh`.
- [evidence: `scripts/image-ref.sh`, used by gen-compose, check-fleet, ensure-image] One shared parser for the `image` file, so three scripts cannot disagree about what is valid. Chosen in pre-flight, before Task 1.
- [evidence: `5a9a4e4`..`118212d`, `cc52166`] The key-file scan stayed strict. Fixtures were deleted narrowly (Go `testdata`, CPython `test`, two named files) and only pip's `cacert.pem` is allowlisted; a planted `id_rsa` next to it still fails.
- [evidence: final review, `7d0a761`] The whole-branch review reproduced a real regression (custom `ORCA_IMAGE` set only in `.env` made `update.sh` abort) and a login-shell PATH loss, neither caught by any per-task review.
- [evidence: `2ff6bb3`] A fail-open in the new check loop (empty `--print-images` passed with zero checks) was caught at Task 4 review and closed with a test.

## 2. Misses

- 🟡 [painful | evidence: `5a9a4e4` then `1ce3060`] My blanket `*.pem` delete ruling removed pip's vendored CA bundle and broke `pip install`; the task reviewer caught it. Rulings that delete files from an image need a pip/TLS smoke before being handed to an implementer.
- 🟡 [painful | evidence: final review item 1] `check-fleet.sh` read `ORCA_IMAGE` only from the environment while compose also reads `.env`. The plan's own Review Focus listed custom `ORCA_IMAGE`, but the tests only exercised the env var.
- 🟡 [painful | evidence: final review item 2] Every tool check used `docker run --entrypoint <tool>`, so a login shell losing PATH (Debian `/etc/profile`) went unnoticed until the final review.
- 🟡 [painful | evidence: `git filter-branch` of 5 commits] The fix agent signed its commits with the wrong model trailer; I rewrote 5 local commits. The attribution line should be in the dispatch prompt (it was for tasks 1-8, missing for the fix wave).
- 📌 [nit | evidence: Task 5 report] First build failed because `ARG PYENV_VERSION` collides with pyenv's own variable; the plan used that name.
- 📌 [nit | evidence: `verify.md` §7] The dev image is about 4 GB on disk, against "roughly a gigabyte" in the proposal.

## 3. Plan deviations

| Plan task | What changed | Why |
|-----------|--------------|-----|
| 1 / 2 | `scripts/image-ref.sh` created in Task 1, not Task 2 | Avoids writing the parser inline and refactoring it one task later |
| 2 | check-fleet's "unexpected files" allowlist gained `image` | Otherwise a valid `image` file failed the hygiene check |
| 5 | ARG `PYENV_GIT_TAG` instead of `PYENV_VERSION`; extra `/home/orca/go/bin` on PATH, `libzstd-dev`, rustup self-update off; ownership set inside install layers (5.4 GB to 4.0 GB) | See §5; plan text updated |
| 5 / 6 | Key-file handling: deletion of fixtures in Dockerfile, plus a one-file allowlist in `check-image.sh` (started in Task 5) | `check-image.sh` flagged public test keys in Go and CPython trees |
| 6 | Added a failure when `pyenv global` is empty or `system` | Otherwise "python matches pyenv global" could pass vacuously |
| 7 | `build-dev` needs `packages: write`, not `read` | It pushes the per-arch dev tag |
| 8 | Steps 3 (host end-to-end) and 4 (push, CI confirmation) not executed | They recreate containers and publish; they need the user's go-ahead |
| (new) | Final fix wave: `.env` ORCA_IMAGE, login-shell profile, narrower certifi prune, `--rebuild` tests, docs | Findings of the whole-branch review |

## 4. Skill / workflow compliance

| Skill                                            | Used |
|--------------------------------------------------|------|
| superpowers:brainstorming                        | ✓ (`brainstorm.md` exists from the earlier session) |
| superpowers:writing-plans                        | ✓ (`plan.md`) |
| superpowers:using-git-worktrees                  | ✗ |
| superpowers:subagent-driven-development          | ✓ |
| (transitive) superpowers:test-driven-development | ✓ (RED/GREEN evidence in implementer reports for offline-testable tasks) |
| (transitive) superpowers:requesting-code-review  | ✓ (per-task reviewers, final reviewer, scoped re-review; a few small diffs were inspected by the controller instead, recorded as rulings) |
| superpowers:finishing-a-development-branch       | pending (waits for the push / PR decision) |

### Deliberately Skipped Skills

- **`superpowers:using-git-worktrees`**
  - **What was skipped**: creating a worktree; the work ran in place on a new branch `add-dev-image` in the main checkout.
  - **Why this cycle**: the user answered the isolation prompt with "Work in place on a new branch". The change directory `openspec/changes/add-dev-image/` was untracked at session start (`git status` showed `?? openspec/changes/add-dev-image/`), so a worktree would not have contained it.
  - **How to prevent recurrence**: `one-off — schema boundary case`: the schema assumes the change artifacts are committed before apply; here they were untracked and the user chose in-place. If this repeats, add a `CLAUDE.md` trigger: commit the change directory before running apply so a worktree can see it.

## 5. Surprises

- pyenv reads `PYENV_VERSION` as the active Python version, so an ARG with that name broke the build.
- Public test fixtures (`*.pem`) inside the Go source tree and CPython's `test` directory tripped the image secret scan; a fixture file in Go (`platform_root_key.pem`) is a published test private key.
- pip vendors certifi, so deleting every `*.pem` breaks `pip install`.
- Debian's `/etc/profile` resets `PATH` for non-root users, so `ENV PATH` is not enough for login shells.
- The dev image is about 4 GB on disk; chown in a separate layer had added another 1.4 GB.
- `docker compose config` honours `.env` while a plain `${ORCA_IMAGE:-...}` in a script does not.

## 6. Promote candidates → long-term learning

- [ ] 🟡 **Check what compose reads from `.env` whenever a script mirrors a compose default** → **Promote to project CLAUDE.md** (`CLAUDE.md`, a "gotchas" section)
  > **Why**: `check-fleet.sh` ignored `ORCA_IMAGE` in `.env` and broke `update.sh` for custom-image users (final review item 1).
  > **How to apply**: any script that computes a default which compose also computes (images, ports, project names): derive it through the same script (`ensure-image.sh --print-image`) and test with the value in `.env` only.
- [ ] 🟡 **Verify tools through a login shell, not only via `docker run --entrypoint`** → **Promote to project CLAUDE.md**
  > **Why**: PATH was lost in `bash -lc` and no check noticed (final review item 2).
  > **How to apply**: whenever an image check asserts "available on PATH", include a `bash -lc 'command -v ...'` case.
- [ ] 🟡 **A ruling that deletes files from an image needs a functional smoke of the tool that owns them** → **Promote to memory** (type: feedback)
  > **Why**: my `*.pem` delete removed pip's certifi bundle (`5a9a4e4`, fixed in `1ce3060`).
  > **How to apply**: before ruling on stripping or allowlisting files flagged by a scan, check what the owning package uses them for.
- [ ] 📌 **Put the commit attribution line in every dispatch prompt, including fix waves** → **Promote to memory** (type: feedback)
  > **Why**: the final fix agent used a different model trailer and 5 local commits had to be rewritten.
  > **How to apply**: copy the session's attribution line into each implementer and fix-agent prompt.
- [ ] 📌 **Commit the change artifacts before apply when a worktree is wanted** → **One-off** (record only)
  > **Why**: untracked `openspec/changes/<name>/` makes a worktree useless (§4).
  > **How to apply**: only relevant if the schema is run with isolation; carry to the next cycle for re-evaluation.
