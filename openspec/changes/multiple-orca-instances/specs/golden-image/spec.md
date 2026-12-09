## ADDED Requirements

### Requirement: Single shared base image
The repository SHALL provide one Dockerfile that builds the golden image used by every fleet instance, containing `orca serve`, the Claude CLI and the common tools the instances need.

#### Scenario: Two instances share one image
- **WHEN** a personal instance and a work instance are started
- **THEN** both containers run from the same image reference

### Requirement: No secrets, identity or state in the image
The golden image MUST NOT contain secrets, per-instance identity, Tailscale credentials or instance state.

#### Scenario: Image inspected for credentials
- **WHEN** the built image is inspected
- **THEN** it contains no SSH keys, tokens or Tailscale auth keys

### Requirement: Manual upgrade without data loss
The fleet SHALL be upgradable by pulling or rebuilding the image and recreating the containers, and the instance state held in named volumes MUST survive the upgrade.

#### Scenario: Recreate an instance on a new image
- **WHEN** the image is rebuilt and an instance's container is recreated
- **THEN** its worktrees and Claude state are still present in its named volumes
