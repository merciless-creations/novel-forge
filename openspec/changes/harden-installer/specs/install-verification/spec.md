# Install Verification

## ADDED Requirements

### Requirement: No Step Reports Unverified Success

An installation step SHALL report success only after observing evidence that the step achieved its goal. A step SHALL NOT suppress the exit status of its own operations. Where a step tries several strategies in sequence, exhausting all strategies without success SHALL be a failure.

#### Scenario: Dependency install fails

- **WHEN** the dependency install for a provisioned component exits non-zero under every available strategy
- **THEN** setup SHALL report that component as failed
- **AND** setup SHALL exit non-zero
- **AND** setup SHALL NOT print a success indicator for that component

#### Scenario: Fallback strategy succeeds

- **WHEN** the first install strategy fails and a fallback strategy succeeds
- **THEN** setup SHALL report success
- **AND** setup SHALL note which strategy was used

#### Scenario: Error output is preserved

- **WHEN** an install step fails
- **THEN** the underlying command's error output SHALL be shown to the user
- **AND** SHALL NOT be discarded

#### Scenario: Success claim is evidence-backed

- **WHEN** a step reports a component as installed
- **THEN** that claim SHALL follow a check that located the installed artefact or invoked it successfully

### Requirement: Preflight Verifies Tools Before Mutating

Setup SHALL verify every required external tool, with a documented minimum version where version matters, before making any change to the user's system. Preflight failure SHALL leave the system exactly as it was found.

#### Scenario: Missing required tool

- **WHEN** a required tool is absent and cannot be installed by the detected package manager
- **THEN** setup SHALL fail during preflight
- **AND** SHALL name the tool and the supported installation methods
- **AND** SHALL NOT have created any directory, file, service, or container

#### Scenario: Tool present but below minimum version

- **WHEN** a required tool is present at a version below the documented minimum
- **THEN** setup SHALL fail during preflight naming the found version and the required version

#### Scenario: All preflight checks pass

- **WHEN** every required tool is present at an acceptable version
- **THEN** setup SHALL report the detected versions
- **AND** SHALL proceed to the first mutating step

### Requirement: External Dependencies Are Pinned

Every externally fetched dependency SHALL be acquired at an explicitly pinned version. Source repositories SHALL be cloned at a tag or commit. Container images SHALL be referenced by digest or exact version tag, never by a floating tag. Package installs SHALL specify versions. Pinned versions SHALL be recorded in one place in the repository.

#### Scenario: Repository is cloned at a pin

- **WHEN** setup clones an external source repository
- **THEN** the clone SHALL check out the recorded tag or commit
- **AND** SHALL NOT track the default branch

#### Scenario: Container image is pinned

- **WHEN** setup starts a container
- **THEN** the image reference SHALL include an exact version or digest
- **AND** SHALL NOT be `latest`

#### Scenario: Pin cannot be resolved

- **WHEN** a pinned tag, commit, or image version no longer exists upstream
- **THEN** setup SHALL fail naming the unresolvable pin
- **AND** SHALL NOT silently fall back to the latest available version

### Requirement: Provisioned Services Pass A Health Check

After provisioning, setup SHALL start each provisioned MCP server and confirm it completes a protocol handshake and responds to a capability enumeration. A server that is configured but unreachable SHALL be reported as failed.

#### Scenario: Server responds

- **WHEN** a provisioned MCP server is started during post-install verification
- **THEN** the server SHALL complete a handshake and return its tool list
- **AND** setup SHALL record the server as verified

#### Scenario: Server fails to start

- **WHEN** a provisioned MCP server does not start or does not respond within its timeout
- **THEN** setup SHALL report that server as failed with the captured error output
- **AND** the generated configuration SHALL NOT mark that server as enabled

#### Scenario: Optional server is absent

- **WHEN** a server was not selected for installation
- **THEN** no health check SHALL be attempted for it
- **AND** its absence SHALL NOT be reported as a failure

### Requirement: Review Capability Is Verified End To End

Setup SHALL verify that the installed configuration can perform an editorial review, by running a minimal review against a bundled fixture and confirming a structured result is returned. An installation that cannot review SHALL NOT be reported as successful.

#### Scenario: Review model is reachable

- **WHEN** post-install verification runs a review against the bundled fixture
- **THEN** the configured model provider SHALL return a result
- **AND** setup SHALL report the provider and model that served the request

#### Scenario: No model provider is configured

- **WHEN** OpenCode has no usable model provider configured
- **THEN** setup SHALL fail naming the missing configuration
- **AND** SHALL direct the user to the provider setup step

#### Scenario: Provider is configured but rejects the request

- **WHEN** the configured provider returns an authentication or quota error
- **THEN** setup SHALL fail reporting the provider's error
- **AND** SHALL NOT report the installation as complete

#### Scenario: Fixture review returns expected findings

- **WHEN** the bundled fixture containing known violations is reviewed
- **THEN** the result SHALL include at least one finding
- **AND** a result containing zero findings SHALL be treated as a verification failure

### Requirement: Installation Is Versioned And Idempotent

Setup SHALL record an install version marker containing the framework version, the install timestamp, and the resolved dependency pins. Re-running setup against an installation at the same version SHALL verify and repair without duplicating state.

#### Scenario: Marker is written

- **WHEN** an installation completes successfully
- **THEN** a version marker SHALL be written recording framework version, timestamp, and resolved pins

#### Scenario: Re-run at the same version

- **WHEN** setup is re-run against an installation whose marker matches the current version
- **THEN** setup SHALL verify each component and repair only what is missing or broken
- **AND** SHALL NOT duplicate services, containers, directories, or configuration entries

#### Scenario: Re-run after partial failure

- **WHEN** setup is re-run against a target with no marker and an incomplete set of installed components
- **THEN** setup SHALL classify the installation as partial
- **AND** SHALL complete the remaining steps without redoing completed work destructively

#### Scenario: Installation predating version markers

- **WHEN** setup is re-run against a target with no marker and a complete set of components installed by a framework version that predates version markers
- **THEN** setup SHALL classify the installation as legacy rather than as partial or absent
- **AND** SHALL treat it as the earliest known version for the purpose of selecting migrations
- **AND** SHALL run the upgrade path rather than a fresh install

#### Scenario: Install state is reported before any mutation

- **WHEN** setup determines the installation state
- **THEN** it SHALL report the detected state and the evidence that produced it before modifying anything
- **AND** SHALL exit non-zero without modifying anything when the state cannot be determined

### Requirement: Upgrade Path Is Explicit

When setup detects an installation at an older version, it SHALL run an upgrade rather than a fresh install. Upgrade SHALL report the version transition, SHALL apply required migrations in order, and SHALL fail without partial application if any migration fails.

#### Scenario: Older version detected

- **WHEN** setup finds a version marker older than the current framework version
- **THEN** setup SHALL report the source and target versions
- **AND** SHALL run the migrations registered between them in order

#### Scenario: Migration fails

- **WHEN** a migration step fails during upgrade
- **THEN** upgrade SHALL stop at that step
- **AND** SHALL report which migrations applied and which did not
- **AND** the version marker SHALL record the last successfully applied migration

#### Scenario: Newer marker than installer

- **WHEN** the version marker records a version newer than the installer being run
- **THEN** setup SHALL refuse to downgrade
- **AND** SHALL exit non-zero explaining the mismatch

### Requirement: Uninstall Is Supported

The framework SHALL provide an uninstall operation that stops and removes installed services, removes provisioned containers, removes installed binaries and MCP server directories, and removes framework configuration. Uninstall SHALL NOT remove the user's novels repository, manuscripts, or secrets without explicit opt-in.

#### Scenario: Default uninstall preserves author content

- **WHEN** uninstall runs with default options
- **THEN** services, containers, installed binaries, and framework configuration SHALL be removed
- **AND** the novels repository and its contents SHALL remain untouched

#### Scenario: Uninstall reports what it will remove

- **WHEN** uninstall is invoked
- **THEN** it SHALL list the paths, services, and containers it will remove
- **AND** SHALL require confirmation before removing anything

#### Scenario: Uninstall is safe when partially installed

- **WHEN** uninstall runs against a system where only some components are present
- **THEN** it SHALL remove what exists
- **AND** SHALL NOT fail on components that were never installed

### Requirement: Installation Summary Reflects Actual State

The closing summary SHALL report the verified state of each component, distinguishing installed and verified, installed but unverified, skipped by user choice, and failed. The summary SHALL NOT present a uniform success message when any component failed.

#### Scenario: Mixed outcome is reported honestly

- **WHEN** one optional component was skipped and another failed verification
- **THEN** the summary SHALL list each component with its distinct outcome
- **AND** the overall exit status SHALL be non-zero because of the failure

#### Scenario: Full success

- **WHEN** every selected component installs and verifies
- **THEN** the summary SHALL report all components verified
- **AND** setup SHALL exit zero
