## 1. Compose generation

- [x] 1.1 Add failing test `scripts/check-gen-secrets.sh` (present, absent, symlink, file) and register it in `check-all.sh`
- [x] 1.2 Add the optional mount to `scripts/gen-compose.sh`

## 2. Host checks and setup

- [x] 2.1 Check `secrets/` in `scripts/preflight.sh`, with cases in `scripts/check-preflight.sh`
- [x] 2.2 Create `secrets/` in `scripts/setup-secrets.sh`, with cases in `scripts/check-setup-secrets.sh`
- [x] 2.3 Guard the mount in `scripts/check-fleet.sh`, with mutation cases in `check-gen-secrets.sh`

## 3. Docs and acceptance

- [ ] 3.1 Document in `docs/host-secrets.md` (layout, modes, kubeconfig example, prod checklist, removal)
- [ ] 3.2 Run `scripts/check-all.sh`
- [ ] 3.3 (User-run) On a live instance, read a file in `/home/orca/.secrets` and confirm writing fails
