# Tasks — Harden Installer

## 1. Test Harness

- [x] 1.1 Add `shellcheck` to the development prerequisites and fix all findings in `setup.sh`, `lib/platform.sh`, `lib/watcher.sh`, and `lib/notify.sh`
- [x] 1.2 Add a bats (or equivalent) test harness for shell functions, runnable from the repository root with no installation side effects
- [x] 1.3 Add a containerised integration target that runs `setup.sh` end to end against a disposable Linux image
- [x] 1.4 Add a CI workflow running shellcheck, unit tests, and the containerised install on every push and pull request
- [x] 1.5 Document how to run each test target locally in the contributor documentation

## 2. Dependency Pinning

- [x] 2.1 Create a pins file recording the ref for each cloned repository, the exact container image version, and version constraints for every package install
- [x] 2.2 Replace the unpinned `git clone` of the Graphiti repository with a clone at the pinned ref
- [x] 2.3 Replace the unpinned `git clone` of the AI Writers Workshop repository with a clone at the pinned ref
- [x] 2.4 Replace the `:latest` container image reference with the pinned version
- [x] 2.5 Add version constraints to every `uv`, `pip`, and `uv tool install` invocation
- [x] 2.6 Fail with a named error when a pinned ref or image version cannot be resolved upstream
- [x] 2.7 Add a test asserting that no fetch in `setup.sh` resolves to a floating ref

## 3. Honest Failure Reporting

- [x] 3.1 Remove every `|| true` terminator from install commands in `setup.sh`
- [x] 3.2 Remove every `2>/dev/null` that discards error output from an install command
- [x] 3.3 Split each install step into an action function and a check function, with the check gating the success log
- [x] 3.4 Make multi-strategy steps report which strategy succeeded, and fail when all strategies are exhausted
- [x] 3.5 Ensure every failure path prints the underlying command's error output
- [x] 3.6 Ensure every failure message names the component and states a user-actionable next step
- [x] 3.7 Add tests asserting a simulated dependency failure produces a non-zero exit and no success indicator for that component

## 4. Preflight

- [x] 4.1 Define the required tool list with minimum versions where version matters
- [x] 4.2 Add version detection helpers to `lib/platform.sh` for each versioned tool
- [x] 4.3 Fail preflight when a required tool is absent and cannot be installed by the detected package manager, naming supported installation methods
- [x] 4.4 Fail preflight when a tool is present below its minimum version, naming found and required versions
- [x] 4.5 Guarantee preflight performs no mutation: no directory creation, no file write, no service install, no container start
- [x] 4.6 Print detected versions on successful preflight
- [x] 4.7 Add a test asserting that a failed preflight leaves the filesystem unchanged

## 5. Service Health Checks

- [x] 5.1 Implement a health check that starts an MCP server, completes a protocol handshake, and enumerates its tools
- [x] 5.2 Apply the health check to each provisioned MCP server after installation
- [x] 5.3 Run health checks using the same environment loading mechanism the installed services use
- [x] 5.4 Report a server that fails to start or respond within its timeout as failed, including captured error output
- [x] 5.5 Ensure a server failing its health check is not marked enabled in the generated configuration
- [x] 5.6 Skip health checks for components the user declined, without reporting their absence as a failure

## 6. Review Capability Verification

- [x] 6.1 Create a bundled fixture chapter containing unambiguous violations across front matter, dialogue tags, and sentence openers
- [x] 6.2 Implement a verification step that runs a minimal review against the fixture through the configured provider
- [x] 6.3 Assert the review returns at least one finding, and treat zero findings as a verification failure
- [x] 6.4 Report the provider and model that served the verification request
- [x] 6.5 Fail with a named error when OpenCode has no usable model provider configured, directing the user to provider setup
- [x] 6.6 Fail reporting the provider's error when the provider returns an authentication or quota error
- [x] 6.7 Record the result as unverified rather than failed when the provider is unreachable
- [x] 6.8 Expose the same verification as a standalone diagnostic entry point

## 7. Secret Store Consolidation

- [x] 7.1 Create `~/.config/novel-forge/env` and its parent directory with permissions restricted to the owning user
- [x] 7.2 Restrict permissions on an existing secret file found readable by group or other, and report the correction
- [x] 7.3 Implement an idempotent write that replaces an existing entry for a key in place rather than appending
- [x] 7.4 Implement removal of an entry, disabling dependent components in the generated configuration
- [x] 7.5 Skip prompting for any secret already stored, offering reuse by default
- [x] 7.6 Suppress terminal echo when prompting for a secret and keep values out of shell history
- [x] 7.7 Ensure error messages identify secrets by key name only and never include values
- [x] 7.8 Display presence or a masked fragment when confirming a stored secret, never the full value
- [x] 7.9 Add a test asserting no configured secret value appears anywhere inside the novels repository after install

## 8. Service Manager Secret Loading (ordered before task group 9)

- [x] 8.1 Rewrite `services/com.novel-forge.opencode.plist` to source `~/.config/novel-forge/env` before executing the service binary
- [x] 8.2 Rewrite `services/com.novel-forge.watcher.plist` to source the secret store the same way
- [x] 8.3 Remove the dependency on sourcing the user's interactive shell configuration for secrets from both plists
- [x] 8.4 Confirm both systemd units reference the secret file and tolerate its absence
- [x] 8.5 Ensure every service starts successfully when the secret file is absent, with dependent components reporting unavailability rather than crashing
- [x] 8.6 Add a migration that rewrites the launchd agents on existing macOS installations and verifies the agent starts with secrets available

## 9. Shell Configuration Withdrawal (ordered after task group 8)

- [x] 9.1 Remove the shell configuration `export` writes from `configure_api_keys()`
- [x] 9.2 Add a migration that copies values found only in shell configuration into the secret store
- [x] 9.3 Remove only framework-written `export` lines from the user's shell configuration, leaving all other lines unchanged
- [x] 9.4 Leave the shell configuration unmodified and report suspected obsolete lines when framework authorship cannot be determined with certainty
- [x] 9.5 Add a test asserting no secret value is present in any shell configuration file after install

## 10. Secret Validation

- [x] 10.1 Implement validation for each secret whose validity can be checked by a minimal authenticated request
- [x] 10.2 Report a validated key as verified
- [x] 10.3 Report a rejected key with the provider's reason and offer re-entry or skipping the dependent component
- [x] 10.4 Record a key as stored but unverified when the provider is unreachable, and surface that in the summary
- [x] 10.5 Disable the dependent component in the generated configuration when the user declines an optional secret

## 11. Version Marker, Re-run, Upgrade, Uninstall

- [x] 11.1 Write a version marker on successful install recording framework version, timestamp, and resolved pins
- [x] 11.2 Implement a re-run path that verifies each component and repairs only what is missing or broken
- [x] 11.3 Guarantee re-run duplicates no service, container, directory, or configuration entry
- [x] 11.4 Implement install-state detection classifying a target as absent, legacy, partial, current, or newer, using component fingerprints when no marker is present
- [x] 11.5 Report the detected state and its supporting evidence before any mutation, and exit non-zero without mutating when the state is indeterminate
- [x] 11.6 Detect an incomplete install from an absent marker plus an incomplete component set, and complete remaining steps non-destructively
- [x] 11.7 Classify an unmarked install with a complete component set as legacy, assign it the earliest known version, and route it to the upgrade path
- [x] 11.8 Implement an upgrade dispatcher that reports the version transition and applies registered migrations in order
- [x] 11.9 Stop at the failing migration on upgrade error, report applied and unapplied migrations, and record the last successful step in the marker
- [x] 11.10 Refuse to proceed when the marker records a version newer than the installer, exiting non-zero with an explanation
- [x] 11.11 Implement uninstall removing services, containers, installed binaries, MCP directories, and framework configuration
- [x] 11.12 Preserve the novels repository and its contents on uninstall unless explicitly opted in
- [x] 11.13 List every path, service, and container uninstall will remove and require confirmation before removing anything
- [x] 11.14 Make uninstall succeed against a partially installed system without failing on absent components

## 12. Summary And Documentation

- [x] 12.1 Rewrite the closing summary to report each component as verified, unverified, skipped, or failed
- [x] 12.2 Exit non-zero when any component failed, regardless of how many succeeded
- [x] 12.3 Correct the stale port references in `README.md` at lines 160, 262, and 472
- [x] 12.4 Document the secret store location, its permissions, and how each service manager reads it
- [x] 12.5 Document the upgrade and uninstall procedures
- [x] 12.6 Document the pinned dependency versions and the procedure for bumping them

## 13. Verification

- [x] 13.1 Verify a clean Linux install completes, passes every health check, and exits zero — verified by `./tests/container-install.sh` with `NF_CONTAINER_EXPECT=verified`, which runs `setup.sh` unstubbed as a non-root user inside a disposable Ubuntu container under real systemd, against a real OpenCode binary and the real pinned validator: exit 0, `managed-services=verified`, `editorial-review=verified`. CI runs the same script in its default `unverified-review` mode, where the install correctly refuses before creating anything, because the verified mode needs a model provider credential that only the repository owner holds.
- [ ] 13.2 Verify a clean macOS install completes with secrets loaded from the secret store, with no secret in any shell configuration file — tests simulate macOS plist rendering and migration but do not execute a clean macOS install with live launchd services. The blocker is a credential, not hardware: CI's `macos-latest` runner is a real Mac with launchd and passwordless sudo, but `preflight_review_provider` refuses before any component is installed when `opencode auth login` has never run, so `install_services` is never reached. Closing this needs a model provider credential available to the macOS job, the same one `./tests/container-install.sh` already takes through `NF_CONTAINER_AUTH_FILE` on Linux.
- [x] 13.3 Verify a simulated MCP server failure produces a non-zero exit and leaves that server disabled in the configuration
- [x] 13.4 Verify review verification fails when the provider is misconfigured and succeeds against the bundled fixture when correctly configured
- [x] 13.5 Verify re-running setup twice produces identical system state with no duplicated entries
- [x] 13.6 Verify upgrading a legacy macOS installation preserves working services and secrets across the ordered migration
- [x] 13.7 Verify uninstall leaves the novels repository intact and removes every framework-owned artefact
