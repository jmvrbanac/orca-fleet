# Retrospective: add-docker-sidecar

> Written: 2026-12-10 (after verify passed with warnings)
> Commit range: `2a2837d..bdbda01`
> Worktree: none — worked in place on `master` by the user's choice

---

## 0. Evidence

- **Commit range**: `2a2837d..bdbda01` (18 commits)
- **Diff size**: +1059 / -19 lines across 24 files
- **Tasks done**: 22/23 (3.4 stretch skipped)
- **Active hours**: about 2 days of wall clock (2026-12-09 to 2026-12-10), most of it waiting on user-run steps
- **Subagent dispatches**: about 14 (7 implementers, task reviews, 1 fix round, final review, fix wave, re-review)
- **New external dependencies**: `docker:29-cli` and `docker:29-dind-rootless` images, digest-pinned and tracked by Dependabot; no new packages
- **Bugs encountered post-merge**: n/a (not merged). Found by real runs before merge: 2 (preflight `-r` on securityfs, 725cf61; `check-init-fleet` under `FLEET_DIR`, b6ddfc2)
- **OpenSpec validate state at archive**: pass (2/2)
- **Test coverage signal**: `scripts/check-all.sh` 11/11, new `check-gen-docker.sh` and `check-setup-apparmor.sh` with message-specific mutation tests

```
247366b feat: add docker CLI to golden image
0465e54 feat: apparmor profile and installer for the docker sidecar
2922751 fix: preflight verifies the apparmor profile via docker (root-only profiles file)
d3fd006 feat: generate opt-in docker sidecar
75e55da fix: reject zero docker sidecar limits and warn on prod in any tag
55810d7 feat: check and update the docker sidecar
13aefd5 docs: docker sidecar
fa43d55 docs: use netstat from the dind sidecar in the acceptance check
7e3b139 fix: bridge rootless dockerd to the shared netns on loopback only
50b774b docs: separate verified from inferred statements in docker.md
725cf61 fix: preflight reads the apparmor profiles file instead of trusting -r
2b9a998 docs: mount postgres at /var/lib/postgresql in the docker acceptance steps
362c24d docs: persistence step restarts the same inner container
b6ddfc2 fix: check-init-fleet ignores an inherited FLEET_DIR
d10b651 fix: inner ports on user-defined networks bind loopback
01d0c66 fix: up.sh removes an orphaned dind-<name>; build image before preflight
8b86f55 fix: preflight matches apparmor errors only; setup-apparmor --force needs no fleet
bdbda01 docs: docker.md loopback model, rollback, live acceptance result, known limitations
```

---

## 1. Wins

- [evidence: 7e3b139, design.md D3] The runtime spike caught that the documented loopback-only `-H` was unreachable from the shared netns, before anything shipped.
- [evidence: d10b651] The final whole-branch review found that inner ports on user-defined (compose) networks bound `0.0.0.0` onto the tailnet, a hole the per-task reviews and the acceptance steps all missed. It was reproduced live on a throwaway sidecar and the fix verified the same way.
- [evidence: scripts/testdata golden, check-gen-docker.sh] Fleets without `docker.env` stay byte-identical, enforced by a golden file and re-checked independently by the reviewer against the base generator.
- [evidence: 75e55da] Reviewer caught zero resource limits (`DIND_MEM_LIMIT=0`) that would have silently removed the resource ceiling.
- [evidence: 725cf61, b6ddfc2] Running the real `up.sh` and `update.sh` on the live host exposed two bugs that fixtures could not.

## 2. Misses

- 🟡 [painful | 725cf61] The first preflight tested file permissions with `[ -r ]`, which securityfs lies about; the user hit a false refusal on a real host. Tests used `chmod 000` fixtures that cannot reproduce it.
- 🟡 [painful | d10b651, 01d0c66] Two spec requirements (inner ports on loopback, opt-out removes the sidecar) were only exercised on the default bridge and by config inspection. Both gaps survived 7 task reviews and were found only by the final review.
- 🟡 [painful | b6ddfc2] `update.sh` could never pass its offline checks on a real fleet (`check-init-fleet` inherited `FLEET_DIR`); pre-existing, found only when the acceptance task ran it.
- 📌 [nit | d3fd006, 7e3b139] Two implementer commits carry the `Claude Opus 5.5` trailer instead of the configured Sonnet 5.5; history not rewritten.
- 📌 [nit | ledger] Four re-review minors parked (see §6).

## 3. Plan deviations

| Plan task | What changed | Why |
|---|---|---|
| 1.1 / 4 | Command gained `DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS` and a unix `-H` | Spike: rootless dockerd lives in rootlesskit's netns; Ryuk needs the socket (7e3b139) |
| 3 | Preflight probes via docker when the profiles file is root-only | Profiles file is unreadable to non-root (2922751, 725cf61) |
| 6 | Shipped `docker.env.example` instead of `docker.env` | A live `docker.env` in `examples/` would break check-all |
| 6.5 | `netstat` from the sidecar instead of `ss` | `ss` absent in the golden image (fa43d55) |
| 3.4 | Skipped | Stretch goal |
| (unplanned) | `remove-dind-orphans.sh`, `--default-network-opt` | Final review I-2, I-1 |

## 4. Skill / workflow compliance

| Skill | Used |
|---|---|
| superpowers:brainstorming | ✓ |
| superpowers:writing-plans | ✓ |
| superpowers:using-git-worktrees | ✗ |
| superpowers:subagent-driven-development | ✓ |
| (transitive) superpowers:test-driven-development | ✓ |
| (transitive) superpowers:requesting-code-review | ✓ |
| superpowers:finishing-a-development-branch | ✓ (next step) |

### Deliberately Skipped Skills

- **`superpowers:using-git-worktrees`**
  - **What was skipped**: creating an isolated worktree; work happened directly on `master`.
  - **Why this cycle**: the user answered the apply prompt with "No, work in place on master" (AskUserQuestion, start of the session). It was an explicit consent decision, not an omission.
  - **How to prevent recurrence**: one-off, a declared user preference. The skill itself says to honour it, and the commits stayed local and unpushed. If this recurs, a `CLAUDE.md` default would remove the question.

## 5. Surprises

- `dockerd --ip` only governs the default bridge; compose and user networks ignore it.
- `/sys/kernel/security/apparmor/profiles` reports mode `r--r--r--` but refuses `open` to non-root.
- Inner containers and volumes survive a sidecar recreate (stopped), because the whole docker data root is the volume.
- The `postgres` image moved its data directory in 18+, which broke the acceptance step as written.
- `scripts/update.sh` assumes an upstream-tracking branch and has an unrelated failing test under `FLEET_DIR`.

## 6. Promote candidates → long-term learning

- [ ] 🟡 **Test security properties with the realistic workload, not only the default case** → **Promote to memory** (type: feedback)
  > **Why**: the loopback guarantee passed `docker run -p` tests and failed for compose networks (d10b651).
  > **How to apply**: when a spec says "defaults to X", add a test for the main real-world path (compose/user networks), not only the simplest path.
- [ ] 🟡 **Run the real scripts on the real host before the final review, and treat their failures as test gaps** → **Promote to memory** (type: feedback)
  > **Why**: 725cf61 and b6ddfc2 were invisible to fixture tests.
  > **How to apply**: acceptance tasks should be run before, not after, the whole-branch review when they exercise a script the review will approve.
- [ ] 📌 **Parked: label-filter test in `remove-dind-orphans.sh`, swallowed `docker ps` errors, project-name filter, `--default-network-opt=` equals form** → **One-off** (record only)
  > **Why**: guards present in code but not all covered by tests; no second fix wave by policy.
  > **How to apply**: pick up if the sidecar scripts are touched again; harden the stub in `scripts/check-update.sh` to require the `--filter label=...working_dir=` argument.
- [ ] 📌 **Implementers used the wrong model trailer** → **One-off** (record only)
  > **Why**: dispatch prompts did not state the commit trailer.
  > **How to apply**: include the configured trailer in implementer briefs.
