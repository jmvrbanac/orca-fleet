## ADDED Requirements

### Requirement: Tailscale sidecar per instance
Each instance SHALL join the tailnet through its own Tailscale sidecar, with the Orca container sharing the sidecar's network, and the sidecar MUST join using an auth key that carries that instance's tag.

#### Scenario: Instance appears under its own tag
- **WHEN** an instance and its sidecar start
- **THEN** a node for that instance appears on the tailnet with its own tag

### Requirement: Tier tags
Instances SHALL be tagged by tier: personal, work-dev or work-prod.

#### Scenario: Tier assigned by tag
- **WHEN** a work production instance is defined
- **THEN** its node carries the work-prod tag and not a personal or work-dev tag

### Requirement: Work and personal are walled off
The ACL policy MUST deny all traffic between work-tagged nodes and personal-tagged nodes in both directions.

#### Scenario: Work bot to personal bot
- **WHEN** a work-tagged node tries to connect to a personal-tagged node
- **THEN** the connection is denied

#### Scenario: Personal bot to work bot
- **WHEN** a personal-tagged node tries to connect to a work-tagged node
- **THEN** the connection is denied

### Requirement: Dev may reach prod within work
The ACL policy SHALL allow work-dev nodes to connect to work-prod nodes.

#### Scenario: Dev hands off to prod
- **WHEN** a work-dev node connects to a work-prod node
- **THEN** the connection is allowed

### Requirement: User devices reach all instances
The ACL policy SHALL allow the user's own devices to connect to every instance.

#### Scenario: IDE pairs with any instance
- **WHEN** the user's IDE host connects to a personal or a work instance
- **THEN** the connection is allowed

### Requirement: ACL policy in version control
The Tailscale ACL policy file MUST be stored in the repository, and an instance's tailnet auth key and tags MUST be per-instance config so the tailnet can change later.

#### Scenario: Policy reviewed in the repo
- **WHEN** the repository is checked out
- **THEN** the ACL policy file is present and the image contains no tailnet identity
