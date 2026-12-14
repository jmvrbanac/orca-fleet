# Verification Report

**Change**: `add-dev-image`
**Verified at**: `2026-12-14 07:08`
**Verifier**: Claude (openspec-verify-change), on top of the per-task reviews, the final whole-branch review and its scoped re-review

---

## 1. Structural Validation (`openspec validate --all --json`)

- [x] All items are `"valid": true`

**Result**:

```text
4 items, 4 passed, 0 failed (changes: add-dev-image, multiple-orca-instances; specs: instance-shell-customization, nested-docker)
```

| Item | Type | Issues |
|---|---|---|
| — | — | — |

---

## 2. Task Completion (`tasks.md`)

- [x] All `- [ ]` have become `- [x]` (12/12)

**Incomplete tasks**: none.

| Task | Reason incomplete | Blocks archive? |
|---|---|---|
| — | — | — |

---

## 3. Delta Spec Sync State

| Capability | Sync state | Notes |
|---|---|---|
| dev-image | ✗ pending sync | no `openspec/specs/dev-image/` yet; `openspec archive` syncs it |
| instance-image-selection | ✗ pending sync | no `openspec/specs/instance-image-selection/` yet; `openspec archive` syncs it |

Both capabilities are new (ADDED only), so the sync is a straight copy at archive.

---

## 4. Design / Specs Coherence Spot Check

| Sampled item | design description | specs counterpart | Gap |
|---|---|---|---|
| D1 `image` file | one reference, blank/`#` ignored, regex, regular file | Image file validation + scenarios | none; covered by `check-gen-image.sh` (CRLF, empty, two values, space, bad start, directory, dangling symlink, output untouched) |
| D2 override scope | `image:` under `<<: *orca` of `orca-<name>` only | Override scope | none; tests assert `ts-*`, `dind-*`, other instances unchanged, plus byte-identical golden |
| D3 provisioning | `--print-images`, pull/build dev, unknown fails with hint | Provisioning every image in use | none; fake-docker cases incl. `--rebuild` |
| D4 update/checks | loop over `--print-images`, per-instance expectation in `check-fleet.sh` | Checks before recreation, Fleet consistency check | none; fail-closed when no image resolves; `.env` `ORCA_IMAGE` honoured (found by final review, fixed) |
| D5 Dockerfile.dev | pinned ARGs, sha256-verified Go/rustup, tools in /usr/local and /opt | Dev image contents, Not hidden by home volume, Agent-installable toolchains, Pinned and verified | see drift note 1 |
| D6 dev checks | label-keyed tool checks | Same image guarantees as the base | none; login-shell PATH and `/opt` ownership checks added after final review |
| D7 publishing | per-arch dev build after base, merged multi-arch tags | Multi-arch publication | see drift note 2 |

**Drift warnings** (non-blocking):

1. `PYENV_VERSION` in the plan became `PYENV_GIT_TAG` in the Dockerfile (pyenv reads `PYENV_VERSION` itself). Plan text updated; design.md does not name the ARG.
2. Design D7 gives one final `publish` job gating base and dev tags together, so a dev-image failure also blocks the weekly base publish. Spec only requires "no dev tag on check failure". Left per design; decision for the maintainer (split into `publish` / `publish-dev`).
3. Dev image is about 4 GB on disk (about 1 GB content), larger than the proposal's "roughly a gigabyte". Documented in `docs/upgrade.md`.
4. Debian `nodejs`/`npm` are not version-pinned (design D5 chose Debian packages); pyenv is cloned by tag, not commit SHA.

---

## 5. Implementation Signal

- [x] No unstaged files in the worktree
- [ ] All relevant commits have been pushed: **no**, branch `add-dev-image` has no upstream; nothing was pushed

**Commit range**: `5f2ff34..HEAD` (19 commits, including the openspec artifacts).

---

## 6. Front-Door Routing Leak Detector (warning, non-blocking)

- [x] No files (`docs/superpowers/specs/` does not exist)

---

## 7. Deferred Manual Dogfood vs Automated Test Equivalence

plan.md has no `[~]` rows, so none are recorded as deferred there. Checks that were **not run** in this cycle, listed for the retrospective:

| Not run | Equivalent automated test | Coverage assessment | Real gap? |
|---|---|---|---|
| Plan Task 8 step 3: `update.sh` on a real instance, then `go version` in the container | `check-update.sh` (dry-run order, loops, fail-closed), `check-ensure-image.sh` (fake docker), `check-image.sh`/`check-volumes.sh` on the real dev image, `docker run` smokes | orchestration and image content covered separately; the recreate path with a real dev instance is not exercised | ✅ yes, follow-up: run once on a non-prod instance |
| First `publish-image` / `checks` run in GitHub Actions | YAML parse only | job graph read by eye; no run | ✅ yes, confirm after push |
| arm64 dev image build | none | checksums pinned, build never run | ✅ yes, native arm64 CI job is the first test |
| Checksum-mismatch build failure, as an automated test | manual negative builds (wrong Go and rustup-init sha), logged in task 5 | shown once, not repeated | ❌ acceptable |
| Spec scenario "Install another Python" (`pyenv install` by `orca`) | `/opt/pyenv`, `/opt/rustup` ownership now asserted in `check-image.sh`; manual orca installs succeeded | install itself not automated | ❌ acceptable |

---

## Overall Decision

- [ ] ✅ PASS
- [x] ⚠️ PASS WITH WARNINGS — implementation matches the specs and `scripts/check-all.sh` is green (14/14), but: nothing is pushed, CI workflows and the arm64 build have never run, the host end-to-end run was not done, and the `publish` job coupling (drift 2) awaits a decision.
- [ ] ❌ FAIL

**Next step**: write `retrospective.md`, run `openspec archive`, then finish the branch (push and PR) once the maintainer confirms the host end-to-end run and the publish-job decision.
