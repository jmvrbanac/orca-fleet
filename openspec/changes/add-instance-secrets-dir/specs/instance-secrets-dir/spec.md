## ADDED Requirements

### Requirement: Optional read-only secrets mount
When `<secrets root>/<name>/secrets` is a directory, the generated compose file SHALL mount it read-only at
`/home/orca/.secrets` in `orca-<name>` and in no other service. Without it the output MUST be unchanged.

#### Scenario: Directory present
- **WHEN** one instance has a `secrets` directory
- **THEN** only that instance's `orca-` service gets the mount, read-only

#### Scenario: Directory absent
- **WHEN** no instance has a `secrets` directory
- **THEN** the generated compose file is identical to the one generated before this change

#### Scenario: Not a real directory
- **WHEN** the path is a symlink or a regular file
- **THEN** generation and preflight fail and name the path

### Requirement: Secrets directory permissions
Preflight SHALL require the directory, when present, to have mode 700, its files mode 600, and every entry
to be owned by the container uid.

#### Scenario: Loose mode
- **WHEN** a file in the directory has mode 644
- **THEN** preflight fails and names the file

### Requirement: Setup creates the directory
`setup-secrets.sh` SHALL create an empty `secrets` directory for each instance and MUST NOT change file contents.

#### Scenario: Re-run with content
- **WHEN** the script runs on a directory holding a file with mode 644
- **THEN** the mode becomes 600 and the content is unchanged

### Requirement: Fleet check guards the mount
`check-fleet.sh` SHALL fail unless the mount is present exactly when the directory exists, is read-only, and
comes from that instance's directory.

#### Scenario: Writable mount
- **WHEN** the compose file mounts `/home/orca/.secrets` without read-only
- **THEN** the check fails
