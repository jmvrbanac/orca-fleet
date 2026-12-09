## ADDED Requirements

### Requirement: Compose-defined instances
The repository SHALL define each fleet instance in docker-compose as an `orca` service paired with a Tailscale sidecar service, and adding an instance MUST need only a new `instances/<name>/` directory and its service entries.

#### Scenario: Add an instance
- **WHEN** a new instance directory and its compose service entries are added
- **THEN** `docker compose up` starts the instance without changes to the image

### Requirement: Per-instance non-secret config
Non-secret config for each instance (tags, Claude config contents and its `CLAUDE.md`) SHALL live in `instances/<name>/` in the repository.

#### Scenario: Instance config is separate
- **WHEN** two instances are defined
- **THEN** each reads its Claude config from its own `instances/<name>/` directory and not from the other's

### Requirement: Per-instance secrets kept outside the repo
Secrets for each instance (SSH keys, tokens and the Tailscale auth key) MUST be per-instance files on the host, outside the repository, with `chmod 600`, and SHALL be mounted into the containers read-only.

#### Scenario: Secrets are not in version control
- **WHEN** the repository contents are listed
- **THEN** no instance secret file is present

#### Scenario: Secrets mounted read-only
- **WHEN** an instance container writes to its secrets mount
- **THEN** the write fails

### Requirement: Identity set by mounted credentials
Whether an instance acts as the user or as its own principal SHALL be determined only by which credentials are mounted into it.

#### Scenario: Bot identity vs user identity
- **WHEN** one instance is mounted with a bot's GitHub credentials and another with the user's
- **THEN** each acts on GitHub as its own mounted identity with no code difference between them

### Requirement: Per-instance state volumes
Each instance SHALL keep its worktrees and Claude state in its own named volumes.

#### Scenario: State does not cross instances
- **WHEN** a worktree is created in one instance
- **THEN** it is not visible in another instance
