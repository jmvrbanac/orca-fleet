# nested-docker Specification

## Purpose

Let an Orca instance run its own containers (Docker, Compose, Testcontainers) without giving it the host Docker socket: an opt-in, per-instance rootless Docker-in-Docker sidecar that shares the instance's Tailscale network namespace, keeps its API and published ports on loopback, and is resource-limited and AppArmor-gated.

## Requirements

### Requirement: Opt-in per instance
An instance SHALL get a Docker daemon only when `fleet/instances/<name>/docker.env` exists; instances without that file MUST be generated with no Docker sidecar, no extra volume and no `DOCKER_HOST`.

#### Scenario: Instance without docker.env
- **WHEN** compose is generated for an instance that has no `docker.env`
- **THEN** no `dind-<name>` service, no `<name>-docker` volume and no `DOCKER_HOST` variable exist for it

#### Scenario: Instance with docker.env
- **WHEN** compose is generated for an instance that has an (even empty) `docker.env`
- **THEN** a `dind-<name>` service and a `<name>-docker` volume exist for it and `orca-<name>` has `DOCKER_HOST` set

### Requirement: Sidecar shares the instance network namespace
The Docker sidecar MUST use `network_mode: service:ts-<name>`, MUST NOT define `ports:` or `networks:`, and `orca-<name>` SHALL start only after the daemon reports healthy.

#### Scenario: Inner service reachable on localhost
- **WHEN** a container published on port 5432 runs in the instance's Docker daemon
- **THEN** a process in `orca-<name>` reaches it at `localhost:5432`

#### Scenario: No alternative network path
- **WHEN** the generated compose is validated
- **THEN** `dind-<name>` has no `ports:` and no `networks:` key

### Requirement: Daemon and inner ports stay off the tailnet
The Docker daemon API MUST listen only on the loopback interface, and ports published by inner containers SHALL default to loopback.

#### Scenario: Daemon API not reachable from other hosts
- **WHEN** another tailnet node or another container connects to the instance's `:2375`
- **THEN** the connection fails

#### Scenario: Default publish address
- **WHEN** an inner container runs with `-p 5432:5432`
- **THEN** the port is bound to `127.0.0.1` and is not reachable from the tailnet

### Requirement: No host Docker access
The fleet MUST NOT mount the host Docker socket into any service, `orca-<name>` SHALL keep `cap_drop: [ALL]`, `no-new-privileges` and uid 1000, and `dind-<name>` SHALL be the only privileged service.

#### Scenario: Host socket never mounted
- **WHEN** the generated compose is validated
- **THEN** no service has a bind mount whose source contains `docker.sock`

#### Scenario: Only the sidecar is privileged
- **WHEN** the generated compose is validated
- **THEN** every `privileged: true` service is a `dind-<name>` service, and every `orca-<name>` has all capabilities dropped

### Requirement: Host AppArmor profile prerequisite
The repository SHALL ship an AppArmor profile that permits user namespaces for the sidecar and a script that installs and loads it, and `up.sh` MUST refuse to start when any instance enables Docker while the profile is not loaded on a host that uses AppArmor.

#### Scenario: Profile missing
- **WHEN** `scripts/up.sh` runs, an instance has `docker.env` and the profile is not loaded
- **THEN** it exits non-zero with a message naming `scripts/setup-apparmor.sh`

#### Scenario: Installer dry run
- **WHEN** `scripts/setup-apparmor.sh --dry-run` runs
- **THEN** it prints the steps it would take and changes nothing on the host

### Requirement: Inner state persists
Images, volumes and containers of the instance's Docker daemon SHALL persist in the per-instance volume `<name>-docker` across sidecar recreation, and MUST NOT be shared with another instance.

#### Scenario: Data survives sidecar recreate
- **WHEN** the sidecar is recreated after data was written to an inner named volume
- **THEN** a new inner container using that volume sees the data

#### Scenario: State does not cross instances
- **WHEN** an image is pulled in one instance's daemon
- **THEN** it is not present in another instance's daemon

### Requirement: Sidecar resource ceiling
The sidecar SHALL have memory and CPU limits taken from `DIND_MEM_LIMIT` and `DIND_CPUS` in `docker.env`, with defaults when unset.

#### Scenario: Defaults applied
- **WHEN** `docker.env` is empty
- **THEN** the generated `dind-<name>` has a memory limit and a CPU limit set

#### Scenario: Override applied
- **WHEN** `docker.env` sets `DIND_MEM_LIMIT=8g`
- **THEN** the generated `dind-<name>` has a memory limit of 8g

### Requirement: Docker CLI available in the golden image
The golden image SHALL contain the Docker CLI and compose plugin, MUST NOT set `DOCKER_HOST`, and MUST remain a single image shared by all `orca-*` services.

#### Scenario: CLI present
- **WHEN** `docker version --format '{{.Client.Version}}'` runs in the image
- **THEN** it prints a client version

#### Scenario: Inert without a daemon
- **WHEN** an instance without `docker.env` runs `docker ps`
- **THEN** it fails to connect and nothing else in the instance is affected

### Requirement: Prod enablement is visible
The generator SHALL print a warning when Docker is enabled on an instance whose tag contains `prod`.

#### Scenario: Warning on prod tag
- **WHEN** compose is generated and an instance tagged `tag:orca-prod` has `docker.env`
- **THEN** a warning naming that instance is printed to stderr and generation still succeeds
