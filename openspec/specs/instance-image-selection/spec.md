# instance-image-selection Specification

## Purpose

TBD - created by archiving change add-dev-image. Update Purpose after archive.

## Requirements

### Requirement: Optional per-instance image file
An instance SHALL be able to choose its image with an optional regular file `fleet/instances/<name>/image` containing one image reference; when the file is absent the instance MUST use the default image exactly as before.

#### Scenario: No image file
- **WHEN** a fleet has no `image` file in any instance directory
- **THEN** the generated compose file is byte-identical to the output without this feature

#### Scenario: Image file present
- **WHEN** `instances/alpha/image` contains `orca-fleet/dev:latest`
- **THEN** the service `orca-alpha` has `image: orca-fleet/dev:latest` and every other service keeps its previous image

### Requirement: Image file validation
`gen-compose.sh` MUST reject an `image` file that is not a regular file, is empty (after removing blank lines and `#` comments), holds more than one value, or holds a value outside the pattern `^[A-Za-z0-9][A-Za-z0-9._/:@-]*$`, and MUST name the file in the error without writing the output.

#### Scenario: Empty file
- **WHEN** `instances/alpha/image` exists but has no value
- **THEN** `gen-compose.sh` exits non-zero naming `instances/alpha/image` and leaves the output file unchanged

#### Scenario: Directory or dangling symlink
- **WHEN** `instances/alpha/image` is a directory or a dangling symlink
- **THEN** `gen-compose.sh` exits non-zero with a message that it must be a regular file

### Requirement: Override scope
The image override SHALL apply only to the `orca-<name>` service of the instance that has the file; the `ts-<name>` and `dind-<name>` services and all other instances MUST NOT change.

#### Scenario: Instance with Docker sidecar
- **WHEN** an instance has both `image` and `docker.env`
- **THEN** only `orca-<name>` carries the override and `dind-<name>` is generated as without the image file

### Requirement: Fleet consistency check
`check-fleet.sh` MUST verify that each `orca-<name>` service uses the image from its `image` file, or the default image when it has none, and MUST fail on any other mismatch.

#### Scenario: Wrong image on an instance
- **WHEN** the compose file gives `orca-alpha` an image that differs from `instances/alpha/image`
- **THEN** `check-fleet.sh` fails naming the service

### Requirement: Provisioning every image in use
`ensure-image.sh` SHALL provide `--print-images` listing the default image and every distinct image named by an instance `image` file, and its default and `--rebuild` runs MUST ensure each exists: base and dev images by pulling from GHCR (or building locally when `ORCA_IMAGE_SOURCE=local`), and any other name only if it already exists locally, otherwise failing with a hint.

#### Scenario: Prod-only fleet
- **WHEN** no instance has an `image` file
- **THEN** only the base image is pulled or built and the dev image is not downloaded

#### Scenario: Local build
- **WHEN** an instance names `orca-fleet/dev:latest` and `ORCA_IMAGE_SOURCE=local`
- **THEN** the dev image is built from `image/Dockerfile.dev` on top of the local base image

#### Scenario: Unknown image missing
- **WHEN** an instance names an image that is neither base, dev nor present locally
- **THEN** `ensure-image.sh` exits non-zero with a hint

### Requirement: Checks before recreation
`update.sh` MUST run `check-image.sh` and `check-volumes.sh` on every image in use before recreating containers, and MUST stop without recreating anything if any fail.

#### Scenario: Dev image check fails
- **WHEN** `check-image.sh` fails on the dev image
- **THEN** `update.sh` exits non-zero before the recreate step
