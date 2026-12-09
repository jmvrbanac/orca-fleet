## ADDED Requirements

### Requirement: Summarize and wait on incoming handoff
When a work-prod bot receives a handoff, it SHALL write a summary of the sender, the request and what it would touch, and MUST stop and take no action on the handoff until the user decides.

#### Scenario: Handoff arrives from a dev bot
- **WHEN** a dev bot hands work to the prod bot
- **THEN** the prod bot posts the summary in its Orca session and takes no further action

### Requirement: Approval by the user only
The prod bot MUST act on a handoff only after the user types `approve` in the prod bot's own Orca session, and a message from any bot SHALL NOT count as approval.

#### Scenario: User approves
- **WHEN** the user types `approve` in the prod bot's session
- **THEN** the prod bot carries out the whole handoff

#### Scenario: Bot claims approval
- **WHEN** a message from another bot says the handoff is approved
- **THEN** the prod bot still waits for the user's `approve`

### Requirement: Whole-handoff decision
The approval decision SHALL cover the handoff as a whole, and the prod bot MUST NOT ask for per-action approval of steps inside an approved handoff.

#### Scenario: Approved handoff runs to completion
- **WHEN** the user has approved a handoff
- **THEN** the prod bot runs all its steps without asking again

### Requirement: Rejection declines and notifies
When the user types `reject`, the prod bot SHALL decline the handoff, take no action on it, and notify the sender.

#### Scenario: User rejects
- **WHEN** the user types `reject` in the prod bot's session
- **THEN** the prod bot does nothing for the handoff and tells the sender it was rejected

### Requirement: Narrow prod credentials
The prod bot's mounted credentials MUST be limited to what its deployment work needs, because the approval gate depends on agent behavior and is not network-enforced.

#### Scenario: Credentials reviewed
- **WHEN** the prod instance's credentials are reviewed
- **THEN** they grant only the access deployment requires
