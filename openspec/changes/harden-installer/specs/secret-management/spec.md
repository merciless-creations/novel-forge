# Secret Management

## ADDED Requirements

### Requirement: A Single Protected Secret Store

API keys and other secrets SHALL be stored in exactly one file, `~/.config/novel-forge/env`, owned by the installing user with permissions restricted to that user. No other location SHALL hold a copy of a secret value.

#### Scenario: Secret file is created with restricted permissions

- **WHEN** setup records a secret
- **THEN** the secret file SHALL exist with permissions readable and writable only by the owning user
- **AND** its parent directory SHALL also be restricted to the owning user

#### Scenario: Secret file has wrong permissions

- **WHEN** setup finds an existing secret file readable by group or other
- **THEN** setup SHALL restrict the permissions
- **AND** SHALL report that it did so

#### Scenario: No duplicate secret locations

- **WHEN** an installation completes
- **THEN** no secret value SHALL be present in any shell configuration file, service unit, launch agent, or generated project configuration

### Requirement: Every Service Manager Reads The Same Store

Each installed background service SHALL load its environment from the single secret store, using the mechanism native to its service manager. A service SHALL NOT depend on an interactive shell configuration file to obtain secrets.

#### Scenario: systemd service loads the store

- **WHEN** a systemd user unit is installed
- **THEN** it SHALL reference the secret file as its environment file
- **AND** SHALL tolerate the file being absent without failing to start

#### Scenario: launchd service loads the store

- **WHEN** a launchd agent is installed
- **THEN** its program invocation SHALL source the secret file before executing the service binary
- **AND** SHALL NOT source the user's interactive shell configuration for the purpose of obtaining secrets

#### Scenario: Service starts without secrets configured

- **WHEN** a service starts and the secret file does not exist
- **THEN** the service SHALL start
- **AND** components requiring the missing secrets SHALL report their unavailability rather than crashing the service

### Requirement: The Shell Configuration Write Is Removed In Order

Setup SHALL stop writing secrets to shell configuration files. Because the launchd agent currently obtains secrets only by sourcing the user's shell configuration, the removal SHALL be sequenced: the launchd agent SHALL read the secret store first, and the shell configuration write SHALL be withdrawn only after that change is in place.

#### Scenario: Upgrade on macOS

- **WHEN** an existing macOS installation is upgraded
- **THEN** the launchd agent SHALL be rewritten to source the secret store before any secret is removed from the shell configuration
- **AND** the migration SHALL verify the agent starts with secrets available before proceeding

#### Scenario: Legacy shell exports are cleaned up

- **WHEN** upgrade finds framework-written `export` lines in the user's shell configuration
- **THEN** it SHALL copy any values not already present into the secret store
- **AND** SHALL remove only the lines the framework wrote
- **AND** SHALL leave all other lines in the file unchanged

#### Scenario: Cleanup cannot identify framework-written lines

- **WHEN** upgrade cannot determine with certainty which lines the framework wrote
- **THEN** it SHALL leave the shell configuration unmodified
- **AND** SHALL report the lines it believes are obsolete for the user to remove manually

### Requirement: Secret Writes Are Idempotent

Writing a secret SHALL replace any existing entry for the same key rather than appending. Re-running setup SHALL NOT produce duplicate entries for any key.

#### Scenario: Key is written twice

- **WHEN** setup writes a value for a key that already has an entry
- **THEN** the existing entry SHALL be replaced in place
- **AND** the file SHALL contain exactly one entry for that key

#### Scenario: Re-run with unchanged secrets

- **WHEN** setup is re-run and the user accepts the existing stored values
- **THEN** the secret file SHALL be left unchanged
- **AND** no prompt SHALL require the user to re-enter a value already stored

#### Scenario: Key is cleared

- **WHEN** the user removes a previously configured secret
- **THEN** the entry SHALL be removed from the secret store
- **AND** components depending on it SHALL be disabled in the generated configuration

### Requirement: Secrets Never Reach Logs Or Version Control

Secret values SHALL NOT be printed to standard output or standard error, written to any log, included in any error message, included in any generated configuration committed to git, or placed anywhere inside the user's novels repository.

#### Scenario: Setup echoes a secret prompt

- **WHEN** the user is prompted for a secret
- **THEN** the typed value SHALL NOT be echoed to the terminal
- **AND** SHALL NOT appear in shell history

#### Scenario: A step fails while handling a secret

- **WHEN** a step that uses a secret fails and reports an error
- **THEN** the reported error SHALL identify the key by name only
- **AND** SHALL NOT include the secret value

#### Scenario: Confirmation of a stored secret

- **WHEN** setup confirms that a secret is configured
- **THEN** it SHALL indicate presence and optionally a masked fragment
- **AND** SHALL NOT display the full value

#### Scenario: Novels repository is scanned

- **WHEN** an installation completes
- **THEN** no file inside the novels repository SHALL contain a configured secret value

### Requirement: Configured Secrets Are Validated

A secret whose validity can be checked SHALL be checked at the time it is configured. A secret that fails validation SHALL be reported, and the component depending on it SHALL NOT be reported as working.

#### Scenario: Key is valid

- **WHEN** a provider key is configured and a minimal authenticated request succeeds
- **THEN** setup SHALL report the key as verified

#### Scenario: Key is rejected

- **WHEN** a provider rejects the configured key
- **THEN** setup SHALL report the provider's rejection reason
- **AND** SHALL offer to re-enter the key or skip the dependent component

#### Scenario: Validation cannot be performed

- **WHEN** validation cannot run because the provider is unreachable
- **THEN** setup SHALL record the key as stored but unverified
- **AND** SHALL report it as unverified in the installation summary

#### Scenario: Secret is skipped

- **WHEN** the user declines to configure an optional secret
- **THEN** the dependent component SHALL be disabled in the generated configuration
- **AND** SHALL NOT be marked enabled
