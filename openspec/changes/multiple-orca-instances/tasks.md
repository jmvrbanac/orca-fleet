## 1. Early spikes (settle the open questions)

- [ ] 1.1 Pair one IDE with two throwaway `orca serve` containers and record whether both work side by side (decides design D7)
- [x] 1.2 Re-check Orca docs/CLI for a native handoff-approval feature; note the result in design.md Open Questions

## 2. Golden image

- [x] 2.1 Write the Dockerfile on a current base image with `orca serve`, the Claude CLI and common tools
- [x] 2.2 Verify the built image holds no SSH keys, tokens, Tailscale keys or instance state
- [x] 2.3 Document the manual upgrade steps (rebuild or pull, recreate containers) and confirm named volumes survive

## 3. Fleet instances (compose)

- [ ] 3.1 Create the compose project with an `orca` service plus `ts-<name>` sidecar for a personal instance
- [ ] 3.2 Add a work-dev instance the same way using only a new `instances/<name>/` directory and service entries
- [ ] 3.3 Add per-instance config in `instances/<name>/` (tags, Claude config contents, `CLAUDE.md`)
- [ ] 3.4 Mount per-instance secret files read-only from a host path outside the repo (`chmod 600`) and gitignore any secret patterns
- [ ] 3.5 Give each instance its own named volumes for worktrees and Claude state
- [ ] 3.6 Document how mounted credentials choose "acts as me" vs "own principal"

## 4. Tailnet isolation

- [ ] 4.1 Wire each Orca container to its sidecar with `network_mode: service:ts-<name>` and a tagged auth key from the host secrets
- [ ] 4.2 Write the Tailscale ACL policy file: personal, work-dev and work-prod tags; deny work<->personal; allow work-dev to work-prod; allow the user's devices to all
- [ ] 4.3 Apply the policy and verify each node appears under its own tag

## 5. Prod handoff approval

- [ ] 5.1 Add a work-prod instance with narrowly scoped credentials
- [ ] 5.2 Write the prod bot's instruction file: summarize, wait, act only on the user's `approve`, never on bot messages, `reject` declines and notifies the sender
- [ ] 5.3 Test the flow: dev-bot handoff waits, a bot claiming approval is ignored, `approve` runs the whole handoff, `reject` notifies the sender

## 6. Acceptance

- [ ] 6.1 Two instances (personal and work) start from the same image, each on the tailnet under its own tag
- [ ] 6.2 The IDE pairs with both and sessions use each instance's own keys and Claude config
- [ ] 6.3 ACL checks: work to personal denied, personal to work denied, dev to prod allowed
- [ ] 6.4 A handoff to the prod bot stops and waits for the user's `approve`
