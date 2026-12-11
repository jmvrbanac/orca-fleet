# instance-shell-customization Specification

## Purpose

Let an operator customise the interactive shell of one Orca instance (aliases, PATH, environment) with an opt-in, read-only per-instance file that the image's system-wide bash startup sources, without touching the home volume and without changing fleets that do not use it.

## Requirements

### Requirement: Opt-in per-instance shell file
An instance SHALL load a custom shell startup file only when `fleet/instances/<name>/bashrc_extra` exists as a regular file; instances without it MUST be generated exactly as they are today, with no extra mount and no change to the generated output.

#### Scenario: Instance without bashrc_extra
- **WHEN** compose is generated for a fleet in which no instance has a `bashrc_extra`
- **THEN** the generated output is byte-identical to the output produced before this capability existed

#### Scenario: Instance with bashrc_extra
- **WHEN** compose is generated for an instance that has `bashrc_extra`
- **THEN** `orca-<name>` has exactly one additional volume, the instance's own file mounted at `/etc/orca/bashrc_extra`, and no other service has it

#### Scenario: bashrc_extra is not a regular file
- **WHEN** `instances/<name>/bashrc_extra` exists but is a directory
- **THEN** generation fails with an error naming the instance and the path, so Docker never auto-creates a directory at the mount source

### Requirement: The file is read-only inside the container
The mount MUST be read-only, so a process in the container cannot rewrite the instance's shell startup file.

#### Scenario: Write attempt from the container
- **WHEN** a process in `orca-<name>` tries to modify `/etc/orca/bashrc_extra`
- **THEN** the write fails with a read-only file system error

### Requirement: Loaded by interactive bash shells through a system-wide hook
The image SHALL source `/etc/orca/bashrc_extra`, if it is readable, from `/etc/bash.bashrc`, and MUST NOT depend on `~/.bashrc`, because the home directory is a per-instance volume that shadows image files. The image itself MUST NOT contain `/etc/orca/bashrc_extra`.

#### Scenario: Customisation takes effect in an interactive shell
- **WHEN** `bashrc_extra` defines an alias and a user opens an interactive shell with `docker compose exec orca-<name> bash`
- **THEN** the alias is available

#### Scenario: Works on an existing home volume
- **WHEN** an instance's home volume already holds its own `~/.bashrc`
- **THEN** the hook still loads `bashrc_extra`

#### Scenario: No file, no effect
- **WHEN** an instance has no `bashrc_extra`
- **THEN** interactive shells start normally and print no error

#### Scenario: Non-interactive commands are unaffected
- **WHEN** a process runs a non-interactive command such as `bash -c 'alias'`
- **THEN** `bashrc_extra` is not loaded

### Requirement: A faulty file does not take the instance down
A syntax error or failing command in `bashrc_extra` MUST affect only the interactive shell that sources it, and MUST NOT stop the container or the Orca server.

#### Scenario: Broken file
- **WHEN** `bashrc_extra` contains a failing command
- **THEN** an interactive shell still starts and the Orca server keeps running

### Requirement: Checks guard the mount and the hook
`scripts/check-fleet.sh` SHALL assert on the resolved compose config that at most one mount targets `/etc/orca/bashrc_extra`, that it is read-only, belongs to an `orca-*` service, and uses that instance's own file, and `scripts/check-image.sh` SHALL assert that the hook is present in `/etc/bash.bashrc`.

#### Scenario: Writable mount
- **WHEN** a generated config mounts `/etc/orca/bashrc_extra` without `:ro`
- **THEN** `check-fleet.sh` fails with a message naming the service

#### Scenario: Mount on a sidecar
- **WHEN** a generated config mounts `/etc/orca/bashrc_extra` into a `ts-*` or `dind-*` service
- **THEN** `check-fleet.sh` fails

#### Scenario: Hook removed from the image
- **WHEN** the image's `/etc/bash.bashrc` does not source `/etc/orca/bashrc_extra`
- **THEN** `check-image.sh` fails

### Requirement: Documented scope and limits
The docs MUST state that the file applies to interactive shells only, runs in the agent's shell and so MUST NOT hold secrets, needs the container recreated after an edit, and that environment variables the agent should see belong in `tokens.env`.

#### Scenario: Reader looks up the feature
- **WHEN** a user reads `docs/instances.md`
- **THEN** it explains where the file goes, what it affects, and the four limits above
