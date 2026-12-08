## ADDED Requirements

### Requirement: Withdrawn Components Leave No Install Surface
When Novel Forge withdraws an optional component, setup SHALL NOT clone or install it, SHALL NOT offer it interactively, SHALL NOT accept a selection flag for it, SHALL NOT retain dependency pins used only by it, and SHALL NOT generate, verify, or document a runtime configuration for it.

#### Scenario: Fresh interactive install
- **WHEN** a user runs a fresh interactive installation after AI Writers Workshop is withdrawn
- **THEN** setup SHALL NOT offer AI Writers Workshop
- **AND** setup SHALL NOT clone, install, configure, or verify it

#### Scenario: Retired selection flag is supplied
- **WHEN** setup receives `--with-ai-writers-workshop`
- **THEN** setup SHALL reject the unsupported option through its normal invalid-option behavior
- **AND** SHALL NOT install any part of AI Writers Workshop

#### Scenario: Dependency inventory is inspected
- **WHEN** framework dependency pins and provisioned-component inventory are checked
- **THEN** neither the AI Writers Workshop repository URL nor commit pin SHALL remain
- **AND** AI Writers Workshop SHALL NOT be classified as a provisioned component

### Requirement: Withdrawn Components Are Removed Through Migration
A component withdrawn after release SHALL have an idempotent registered migration because upgrades run migrations rather than the fresh-install repository setup path. Before removing AI Writers Workshop configuration or checkout state, the `0.10.0` migration SHALL deploy `templates/references/narrative-patterns.md`, `templates/skills/narrative-workshop/SKILL.md`, and `templates/AGENTS.md` to their installed paths through `nf_deploy_file`, including its manifest and backup-before-replace behavior. The migration SHALL then remove framework-owned runtime state, configuration, and obsolete install metadata without requiring confirmation, and SHALL preserve anything whose framework ownership cannot be proven.

#### Scenario: Upgrade from an installation that selected the component
- **WHEN** an installation with recorded AI Writers Workshop selection is upgraded across the removal version
- **THEN** the registered migration SHALL deploy the replacement reference, rewritten skill, and revised instruction file before withdrawing the component
- **AND** the deployed files SHALL be recorded in the manifest with author-edited predecessors backed up before replacement
- **AND** the migration SHALL run without asking the user for confirmation
- **AND** SHALL withdraw the component before the new framework version is recorded

#### Scenario: Replacement deployment fails
- **WHEN** any replacement payload file cannot be deployed safely during the `0.10.0` migration
- **THEN** the migration SHALL fail before removing the MCP configuration or checkout
- **AND** the framework version SHALL remain at the last completed migration

#### Scenario: Framework-owned checkout is present
- **WHEN** the recorded checkout path equals the expected AI Writers Workshop path and the recorded ownership token equals the checkout's `.novel-forge-owner` token
- **THEN** the migration SHALL remove that checkout directory

#### Scenario: Checkout ownership is not proven
- **WHEN** the checkout exists but its recorded path, recorded token, or on-disk ownership token is absent or does not match
- **THEN** the migration SHALL preserve the checkout
- **AND** SHALL report why it was not removed

#### Scenario: Migration is resumed
- **WHEN** an interrupted upgrade reruns the AI Writers Workshop removal migration
- **THEN** already-removed state SHALL be treated as success
- **AND** unrelated files and configuration SHALL remain unchanged

### Requirement: Direct Uninstall Cleans Up Legacy Owned Checkout State
Direct uninstall SHALL retain compatibility cleanup for an AI Writers Workshop checkout recorded by a pre-removal installation because uninstall does not run migrations. It SHALL apply the same expected-path and matching-token ownership proof as the migration, SHALL remove a proven framework-owned checkout, and SHALL preserve any checkout whose ownership cannot be proven.

#### Scenario: Pre-removal install is uninstalled directly
- **WHEN** a user runs the new installer's `--uninstall` path against a pre-removal install whose recorded path and token match the expected checkout and `.novel-forge-owner`
- **THEN** uninstall SHALL enumerate and remove the owned AI Writers Workshop checkout
- **AND** SHALL NOT require the `0.10.0` migration to have run first

#### Scenario: Legacy checkout ownership is uncertain during uninstall
- **WHEN** direct uninstall finds a legacy AI Writers Workshop checkout without matching recorded and on-disk ownership evidence
- **THEN** uninstall SHALL preserve the checkout
- **AND** SHALL report why it was not removed

### Requirement: Withdrawn Configuration Is Removed Without Claiming Author Entries
The AI Writers Workshop removal migration SHALL delete only the `ai-writers-workshop` MCP entry from a valid installed `opencode.json`, SHALL preserve every unrelated MCP and author configuration entry, and SHALL preserve a backup before changing the file. `NF_DEPLOY_OWNED_MCP` SHALL cease to list the withdrawn key because ongoing deployment no longer owns or generates it; the migration SHALL perform the one-time withdrawal before that ownership is relinquished.

#### Scenario: Installed configuration contains the withdrawn entry
- **WHEN** a valid installed `opencode.json` contains `.mcp["ai-writers-workshop"]`
- **THEN** the migration SHALL back up the configuration
- **AND** SHALL remove only `.mcp["ai-writers-workshop"]`
- **AND** SHALL preserve every other configuration value

#### Scenario: Installed configuration does not contain the withdrawn entry
- **WHEN** a valid installed `opencode.json` has no AI Writers Workshop entry
- **THEN** the migration SHALL leave the file unchanged

#### Scenario: Installed configuration cannot be safely parsed
- **WHEN** the migration cannot validate the installed `opencode.json` as JSON
- **THEN** the migration SHALL fail with a diagnostic rather than replace or partially edit the file
- **AND** the framework version SHALL remain at the last completed migration

### Requirement: Component Withdrawal Is Reported
The upgrade SHALL report whether AI Writers Workshop was removed or preserved. A successful removal report SHALL identify the configuration and framework-owned checkout state removed; a preservation report SHALL identify the state left in place and the failed ownership proof. The report SHALL NOT claim removal when no removal was verified.

#### Scenario: Owned component state is removed
- **WHEN** the migration removes an AI Writers Workshop configuration entry or framework-owned checkout
- **THEN** the upgrade summary SHALL report the verified removal
- **AND** SHALL identify any backup created

#### Scenario: Unowned checkout is preserved
- **WHEN** ownership proof for an existing checkout fails
- **THEN** the upgrade summary SHALL report that the checkout was preserved
- **AND** SHALL state the ownership condition that failed

#### Scenario: Component was never selected
- **WHEN** no AI Writers Workshop configuration entry or checkout exists
- **THEN** the migration SHALL complete silently for that component
- **AND** SHALL NOT claim that anything was removed
