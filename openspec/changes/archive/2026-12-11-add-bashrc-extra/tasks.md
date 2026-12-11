## 1. Image hook

- [x] 1.1 Append the hook to `/etc/bash.bashrc` in `image/Dockerfile` (root, before `USER orca`): source `/etc/orca/bashrc_extra` if readable; the image ships no such file
- [x] 1.2 `scripts/check-image.sh` asserts the hook line is present in the image's `/etc/bash.bashrc` and that `/etc/orca/bashrc_extra` does not exist in the image

## 2. Generator

- [x] 2.1 `scripts/gen-compose.sh`: when `instances/<n>/bashrc_extra` is a regular file, add `$ref/instances/<n>/bashrc_extra:/etc/orca/bashrc_extra:ro` to `orca-<n>` volumes; fail clearly when it exists but is not a regular file
- [x] 2.2 Output for fleets without any `bashrc_extra` stays byte-identical (existing golden file passes unchanged)
- [x] 2.3 Generator test (new `scripts/check-gen-bashrc.sh`, wired into `scripts/check-all.sh`): exact mount line with the file, no mount without it, only on `orca-*`, directory case rejected; message-specific mutation tests

## 3. Fleet check

- [x] 3.1 `scripts/check-fleet.sh`: on resolved config assert at most one `/etc/orca/bashrc_extra` mount, read-only, only on `orca-*`, source is that instance's own file; mutation tests for writable mount and mount on `ts-*`/`dind-*`

## 4. Docs

- [x] 4.1 `docs/instances.md`: where the file goes, interactive-only scope, no secrets, recreate after editing, env vars belong in `tokens.env`; README pointer
- [x] 4.2 `docs/acceptance.md`: live steps (alias works in `docker compose exec orca-<n> bash`; `bash -c alias` does not load it; write to the file fails read-only; instance without the file unchanged)

## 5. User-run acceptance

- [x] 5.1 Rebuild the image, add a `bashrc_extra` to a dev instance, `scripts/up.sh -d`, run the 4.2 steps; record whether Orca terminals load it (design open question)
- [x] 5.2 An instance without the file is unchanged after `scripts/update.sh`
