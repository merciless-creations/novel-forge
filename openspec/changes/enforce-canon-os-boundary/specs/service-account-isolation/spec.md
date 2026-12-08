# Service Account Isolation

## ADDED Requirements

### Requirement: A Hidden Non-Interactive Service Account Is Provisioned

Installation SHALL provision exactly one local operating-system account dedicated to running the managed OpenCode service, named `novel-forge-agent` or an equivalent name reserved for this purpose. The account SHALL be non-interactive: it SHALL have no usable login shell, no password that permits interactive login, and SHALL NOT appear in the host's normal login surfaces (the Linux login manager and the macOS Login Window). The account SHALL NOT be presented to the novelist as something they sign into, configure, or otherwise interact with directly.

On macOS, the account SHALL be created through `dscl`, following the same shape real-world installers use for a hidden daemon account: an unused numeric `UniqueID` below the interactive-user threshold (500), `UserShell` set to a non-functional shell such as `/usr/bin/false`, `Password` set to `*` (no valid password hash), `IsHidden` set to `1`, and `NFSHomeDirectory` set to a dedicated directory outside `/Users/` and outside the novels repository (for example `/var/novel-forge-agent`). The account's primary group SHALL be a dedicated group created for this purpose, and the account SHALL NOT be a member of `admin`, `wheel`, or `staff`. Every install, upgrade, and repair run SHALL re-assert these properties when the account already exists and installation has proven, per this capability's ownership-proof requirement, that Novel Forge itself created it, so an account that was created, or later modified, outside the framework's control is brought back to the intended shape rather than trusted as already correct. Installation SHALL NOT re-assert these properties against an account it cannot prove it created.

#### Scenario: Account exists after a fresh install

- **WHEN** installation completes on a fresh host
- **THEN** a dedicated service account for the managed OpenCode service SHALL exist on the host
- **AND** the account SHALL have no interactive login shell

#### Scenario: Account is hidden from normal login surfaces

- **WHEN** an author views their host's list of user accounts through its normal login interface
- **THEN** the service account SHALL NOT appear in that list

#### Scenario: Account cannot be used to log in

- **WHEN** an attempt is made to log in interactively as the service account
- **THEN** the login SHALL be refused

#### Scenario: macOS account identity matches the documented shape

- **WHEN** the service account is inspected on macOS after installation
- **THEN** its `UniqueID` SHALL be below 500, its `UserShell` SHALL refuse interactive use, it SHALL have no valid password, its `NFSHomeDirectory` SHALL be outside `/Users/`, and it SHALL NOT belong to `admin`, `wheel`, or `staff`

#### Scenario: Re-running installation re-hardens an account Novel Forge created

- **WHEN** installation, upgrade, or repair runs against a host where the service account already exists, is proven to have been created by Novel Forge per this capability's ownership-proof requirement, and has a weakened property (for example, a valid password, an interactive shell, or membership in `admin`)
- **THEN** installation SHALL correct the property to the intended shape before continuing
- **AND** installation SHALL NOT trust the account's pre-existing state without verifying it

### Requirement: Ownership Of The Service Account, Its Groups, And Its State Directory Is Proven Before Hardening Or Deletion

Before re-asserting the hardened shape of an already-existing service account, primary group, or `novel-forge-status` group, and before uninstallation deletes the service account, its primary group, the status group, or its state directory, installation or uninstallation SHALL first establish that Novel Forge itself created that object. This SHALL use the same provable-ownership pattern already applied in this project to the AI Writers Workshop checkout and the Mem0 binary (`lib/migrations.sh`'s `nf_withdraw_owned_directory()`): a durable record in the install-state marker store, outside the novels repository, naming the object and a per-install ownership token, cross-checked against an on-disk or in-object marker carrying the same token.

Concretely: at the moment Novel Forge first creates the service account, it SHALL write a generated ownership token into the account's comment/GECOS field (Linux) or `RealName` field (macOS), and SHALL record that same token, the account name, and its UID in the install-state marker store. At the moment Novel Forge first creates the service account's state directory, it SHALL write that same token into a `.novel-forge-owner` file inside the directory, exactly as the existing MCP-checkout mechanism does. The primary group and the `novel-forge-status` group SHALL be treated as Novel-Forge-owned only when the service account itself verifies through the check above and the group's GID matches the GID the install-state marker recorded when the group was created; a group whose GID does not match the record, or for which no record exists, SHALL be treated as not provably Novel Forge's even when its name matches.

If, on a subsequent install, upgrade, repair, or uninstall run, any one of these checks does not hold — the install-state marker has no record, the record's path, name, or token does not match, or the on-disk or in-object token is absent or does not match — installation or uninstallation SHALL leave that object (the account, a group, or the state directory) entirely unmodified, SHALL report exactly which object it left alone and why, and SHALL NOT re-harden, re-own, or delete it.

#### Scenario: A pre-existing, unrelated account with the same name is left alone

- **WHEN** installation finds an account named `novel-forge-agent` (or the configured equivalent) that exists but whose comment/`RealName` field does not carry the recorded ownership token, or for which the install-state marker has no record at all
- **THEN** installation SHALL NOT modify that account's shell, password, hidden status, or group memberships
- **AND** installation SHALL abort, naming the account as already in use by an account Novel Forge did not create, rather than adopting or hardening it

#### Scenario: Uninstall preserves an object it cannot prove it created

- **WHEN** uninstallation cannot verify, through the token-and-marker check, that Novel Forge created the service account, its primary group, the status group, or the state directory
- **THEN** uninstallation SHALL leave that object in place
- **AND** uninstallation SHALL report exactly which object it preserved and why, rather than silently succeeding

#### Scenario: Uninstall removes an object it can prove it created

- **WHEN** uninstallation verifies, through the token-and-marker check, that Novel Forge created the service account, its primary group, the status group, and the state directory
- **THEN** uninstallation SHALL remove them as specified elsewhere in this capability

### Requirement: The Author Retains Ownership Of Every Protected Path

The novels repository, its `.git` directory, every series' `canon/`, `lore/`, `manuscript/`, and `outline/` directories, the lifecycle ledger and its seal, `opencode.json`, every installed plugin, and the promotion code SHALL remain owned by the author's own OS account after installation and after every subsequent upgrade. Installation and upgrade SHALL NOT change the owning user of any of these paths to the service account.

#### Scenario: Repository ownership after install

- **WHEN** installation completes
- **THEN** the novels repository, `.git`, every series' canon-region directories, the lifecycle ledger, `opencode.json`, and installed plugins SHALL be owned by the author's OS account

#### Scenario: Ownership is unchanged by upgrade

- **WHEN** an existing install is upgraded
- **THEN** every protected path's owning user SHALL remain the author's OS account after the upgrade completes

### Requirement: The Service Account Receives Scoped Access Through ACLs

The service account SHALL be granted read and traverse access to the entire novels repository through an access control list entry, and write access only to each series' `.forge/staging/` tree, each series' `.forge/received/` tree (and the repository-root `.forge/received/` tree), and the service account's own state directory, also through access control list entries. On Linux, grants SHALL be expressed with POSIX ACLs (`setfacl`). On macOS, grants SHALL be expressed with native ACLs (`chmod +a`). Plain Unix owner/group/other permission bits, including a scheme built around a dedicated group containing only the service account, SHALL NOT be used as the sole mechanism for this grant. A dedicated group combined with `setgid` directories can express the static read-everywhere/write-only-here shape for content that exists at install time, or that the installer itself creates under a controlled umask; that is not the reason to reject it. The actual, decisive reason is narrower and provable: a file's group permission bits are always filtered by the creating process's file-mode creation mask (`umask`) with no override, so a file the author creates later under a restrictive umask (for example `077`) would carry no group-readable bits at all, and the service account's grant would silently fail to apply to it. POSIX default ACLs on Linux, and inherited ACL entries (`file_inherit`/`directory_inherit`) on macOS, are both explicitly exempted from the creating process's umask by design — this is the documented reason default/inherited ACL entries exist as a distinct mechanism from plain mode inheritance — which is what makes the grant survive content the author adds after installation.

#### Scenario: Service account can read canon

- **WHEN** a file under a series' `canon/` directory is read as the service account
- **THEN** the read SHALL succeed

#### Scenario: Service account can write only to staging, received, and its own state directory

- **WHEN** a file is created under a series' `.forge/staging/` tree as the service account
- **THEN** the write SHALL succeed
- **WHEN** a file is created under a series' `.forge/received/` tree, or the repository-root `.forge/received/` tree, as the service account
- **THEN** the write SHALL succeed
- **WHEN** a file is created under the service account's own state directory as the service account
- **THEN** the write SHALL succeed

#### Scenario: Default ACL entries cover newly created content

- **WHEN** a new chapter file is added under an existing series' `manuscript/` directory after installation
- **THEN** the service account's read-and-traverse grant SHALL apply to that new file without a separate install step

#### Scenario: Default ACL entries survive the author's restrictive umask

- **WHEN** the author's own process umask is set to a restrictive value (for example `077`) and the author creates a new file directly under an existing series' protected tree
- **THEN** the service account's read-and-traverse grant SHALL still apply to that new file
- **AND** the file's plain Unix group permission bits, which are subject to the umask, SHALL NOT be relied upon to carry that grant

#### Scenario: ACL-incapable filesystem fails closed

- **WHEN** installation targets a filesystem that does not support the ACL mechanism required on that platform
- **THEN** installation SHALL fail with a message naming the unsupported filesystem
- **AND** installation SHALL NOT fall back to a plain-mode or group-based grant while continuing to install

### Requirement: The `.forge/received/` Directories Exist Before Their ACL Is Applied

Installation SHALL create the repository-root `.forge/received/` directory, and series initialisation and the upgrade path SHALL create each series' `.forge/received/` directory, before the write ACL described in this capability is applied to either. Granting an ACL on a directory that does not yet exist SHALL NOT be treated as satisfying this capability's access requirement.

#### Scenario: The repository-root received directory exists after install

- **WHEN** installation completes
- **THEN** a repository-root `.forge/received/` directory SHALL exist and SHALL carry the service account's write ACL

#### Scenario: A series' received directory exists before its ACL is granted

- **WHEN** a series is initialised, or an existing series is processed by the upgrade path
- **THEN** that series' `.forge/received/` directory SHALL exist
- **AND** it SHALL carry the service account's write ACL immediately afterward

### Requirement: A Series Created After Installation Receives Its Staging And Received ACL Without Re-Running Full Installation

A series the author creates after installation, following the manual series-setup steps already documented in `AGENTS.md`, SHALL receive the service account's write ACL on its `.forge/staging/` and `.forge/received/` directories without requiring the author to grant it manually and without a novels-directory-wide default ACL that would apply write access to paths beyond those two directories. This SHALL be achieved through two existing, author-owned mechanisms, not a new administrator-gated one: the per-series directory-creation sweep that already runs on every `setup.sh` install, upgrade, and `--repair` invocation SHALL also apply the write ACL to `.forge/staging/` and `.forge/received/` for every series it finds; and the DropZone watcher's per-job provisioning SHALL also ensure, idempotently, that its target series' `.forge/staging/` and `.forge/received/` directories exist and carry that ACL before the job is published. Neither mechanism SHALL require administrator privilege, because the author already owns any series directory they create.

#### Scenario: A newly created series gets its ACL from the next setup sweep

- **WHEN** the author creates a new series directory manually and later runs `setup.sh --repair`
- **THEN** that series' `.forge/staging/` and `.forge/received/` directories SHALL carry the service account's write ACL afterward
- **AND** no administrator privilege SHALL be required to apply it

#### Scenario: A newly created series gets its ACL from its first watcher-dispatched job

- **WHEN** the author creates a new series directory manually and then drops a manuscript for it before ever running `setup.sh` again
- **THEN** the watcher SHALL ensure that series' `.forge/staging/` and `.forge/received/` directories carry the service account's write ACL before publishing the job
- **AND** no administrator privilege SHALL be required to apply it

### Requirement: The Startup Health Probe Reapplies The Staging And Received ACL To Guard Against Non-Retroactive Inheritance

Because default and inherited ACL entries apply only to content created directly inside the granted directory, and not to a file moved or renamed into it from elsewhere, the startup health probe SHALL recursively reapply the expected write ACL to every path already under each series' `.forge/staging/` and `.forge/received/` trees and the repository-root `.forge/received/` tree, on every service start. This reapplication SHALL be idempotent and SHALL NOT gate startup; it is a remediation, not a verification check.

#### Scenario: A file moved into staging is brought into ACL conformance on the next start

- **WHEN** a file is moved (rather than created directly) into a series' `.forge/staging/` or `.forge/received/` tree and therefore does not carry the directory's inherited ACL
- **THEN** the next startup health probe run SHALL reapply the expected ACL to that file
- **AND** this reapplication SHALL NOT prevent the service from starting

### Requirement: The Service Account's Access Outside The Novels Repository Is Narrowly Enumerated

The managed OpenCode service's `HOME` environment variable SHALL remain the author's own home directory, not the service account's home, so that OpenCode's provider credential and configuration continue to resolve to the single copy the author already has rather than forking into a second, divergent copy. Outside the novels repository, the service account SHALL receive exactly the following access, through the same ACL mechanism as the novels repository, and no other:

1. Read and execute access to the installed OpenCode binary, and traverse (execute-only) access to every directory between the author's home and that binary.
2. Read and write access to OpenCode's own application directories, rooted at the author's `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_CACHE_HOME`, and `XDG_STATE_HOME` (by default `~/.config/opencode`, `~/.local/share/opencode`, `~/.cache/opencode`, and `~/.local/state/opencode`), including the `auth.json` provider credential inside the data directory. This is the one deliberate exception to this change's otherwise read-only-outside-staging posture: OpenCode itself reads and, on provider token refresh, rewrites its own credential as part of ordinary operation, under both the author's interactive use and the managed service sharing the same `$HOME`. Splitting that credential into two private copies — one for the author's interactive CLI, one for the service — would let either session silently invalidate the other's copy on refresh; granting both principals access to the one file avoids that divergence at the cost of letting the service account write a file that is not canon and is, by design, revocable and re-issuable by the author at any time.
3. On macOS only, read access to `~/.config/novel-forge/env`, because the service's `launchd` job sources that file itself, under the service account's own identity, as part of its startup command. On Linux, no grant on this path is needed: `systemd`'s `EnvironmentFile=` directive is read by the service manager (effectively root) before the process is switched to the service account, never by the service account's own identity.

For every path granted in this requirement, and for the novels working directory substituted into the service unit, the startup health probe's heartbeat file, and the service's log output location named in this capability's health-and-logging requirement, the service account SHALL also receive traverse-only (execute-only) access on every ancestor directory between the author's home (or the filesystem root, for a path outside it) and that target. Granting access to a leaf path, or substituting a literal path into a service unit, does not by itself confer the ability to reach that path through a directory above it that remains closed to the service account.

No other path under the author's home outside the novels repository SHALL be writable by the service account.

#### Scenario: Service account can execute the installed binary

- **WHEN** the managed OpenCode service starts
- **THEN** the service account SHALL be able to read and execute the OpenCode binary at its installed location under the author's home

#### Scenario: Service account can read and refresh its own provider credential

- **WHEN** the managed OpenCode service calls a configured model provider
- **THEN** it SHALL be able to read `auth.json` under the author's OpenCode data directory
- **AND** if the provider flow refreshes the credential, the service SHALL be able to write the updated credential back to that same file

#### Scenario: Linux service needs no grant on the secret-store env file

- **WHEN** the managed OpenCode systemd service starts on Linux
- **THEN** `~/.config/novel-forge/env` SHALL be read by the service manager before the process is switched to the service account
- **AND** the service account SHALL NOT require read access to that file for the service to start with its configured secrets

#### Scenario: macOS service reads the secret-store env file directly

- **WHEN** the managed OpenCode launchd service starts on macOS
- **THEN** the service account SHALL have read access to `~/.config/novel-forge/env`, because the service's own startup command sources that file under its own identity

#### Scenario: No other off-repository path is writable

- **WHEN** every path under the author's home outside the novels repository and outside the paths named in this requirement is inspected
- **THEN** none of them SHALL be writable by the service account

#### Scenario: Every off-repository grant is reachable, not only targeted

- **WHEN** the service account attempts to traverse from the author's home down to any off-repository path granted by this requirement, the novels working directory, the heartbeat file, or the log location
- **THEN** every ancestor directory along that path SHALL grant the service account traverse (execute) access
- **AND** a literal path substitution alone, with no traversal grant on an ancestor directory, SHALL NOT be treated as satisfying this requirement

### Requirement: Checking Service Health And Logs Does Not Require Administrator Privilege

Starting, stopping, restarting, or reinstalling the managed service SHALL continue to require administrator privilege, because it is a system-level unit; this change does not reduce that. Separately, installation SHALL create a second dedicated group (for example `novel-forge-status`) and add the author's own OS account to it. The managed service's log output and a small heartbeat file written by its startup health probe SHALL be readable by that group, so an author who is not an administrator of their own machine can still confirm the service is running and see its recent log output without invoking `systemctl`, `launchctl`, or any privileged command.

#### Scenario: Author checks status without administrator privilege

- **WHEN** the author runs `novel-forge status <series>`
- **THEN** the command SHALL report whether the managed service's heartbeat is current and SHALL show its recent log output
- **AND** the command SHALL NOT require administrator authentication to do so

#### Scenario: Service control still requires administrator privilege

- **WHEN** the author attempts to start, stop, or restart the managed service
- **THEN** the host's normal system-service privilege requirement SHALL apply unchanged

#### Scenario: Only the status group and the service account can read the heartbeat and log

- **WHEN** the heartbeat file and log output are inspected
- **THEN** they SHALL be readable by the service account and by members of the dedicated status group
- **AND** they SHALL NOT be readable by other unrelated accounts on the host

### Requirement: OpenCode Runs As The Service Account

On Linux, the managed OpenCode service SHALL run as a systemd service with its unit's `User=` directive set to the service account, not as a per-login systemd `--user` service. On macOS, the managed OpenCode service SHALL run as a launchd `LaunchDaemon` with its `UserName` key set to the service account, not as a `LaunchAgent` running under the author's own login session.

#### Scenario: Linux service runs as the service account

- **WHEN** the managed OpenCode systemd service is running on Linux
- **THEN** its process owner SHALL be the service account, not the author's OS account

#### Scenario: macOS service runs as the service account

- **WHEN** the managed OpenCode launchd service is running on macOS
- **THEN** its process owner SHALL be the service account, not the author's OS account

#### Scenario: Service unit paths are resolved at install time, not through the service account's own home

- **WHEN** the systemd unit or launchd job is installed or migrated
- **THEN** its working directory, binary path, `HOME` value, and any other author-home-relative path SHALL be the author's literal, already-resolved absolute paths, substituted at install or migration time
- **AND** they SHALL NOT rely on a specifier or variable — such as systemd's `%h` — that resolves against the service account's own home once `User=`/`UserName` names that account

### Requirement: Installation Fails Closed When Provisioning Cannot Be Verified

Installation SHALL verify, after provisioning, that the service account exists, is non-interactive, and holds exactly the intended ACL grants (both inside the novels repository and in the off-repository paths named above), and that no protected path or off-repository path is writable by the service account beyond what is enumerated. If any part of this verification does not hold, installation SHALL abort with a message naming the specific failure and SHALL NOT report the install as successful, SHALL NOT start the managed service under the service account, and SHALL NOT claim OS-level enforcement in any subsequent status report.

#### Scenario: Verification failure aborts installation

- **WHEN** post-provisioning verification finds a protected path writable by the service account
- **THEN** installation SHALL abort
- **AND** the abort message SHALL name the specific path that failed verification
- **AND** the managed service SHALL NOT be started under the service account

#### Scenario: No privilege escalation available

- **WHEN** installation cannot obtain the administrator privilege required to create the service account or apply its ACL grants
- **THEN** installation SHALL abort with an actionable message naming what privilege is required
- **AND** installation SHALL NOT proceed with the author's own OS account running the managed service while claiming the new boundary

#### Scenario: Required account or ACL tooling is missing

- **WHEN** the host lacks the account-management or ACL tooling installation requires
- **THEN** installation SHALL abort naming the missing tool
- **AND** installation SHALL NOT silently continue without the boundary while reporting success

### Requirement: Pre-Existing Filesystem Metadata Is Captured Before Any Ownership Or Permission Change

Before installation or upgrade changes the owning user, owning group, mode, or ACL of any path under the novels repository, or of any off-repository path this capability grants the service account access to (the OpenCode binary, its ancestor directories, OpenCode's XDG application directories, and the macOS secret-store env file), it SHALL record that path's existing owning user, owning group, mode, and ACL entries (if any) in a durable record kept outside the novels repository's working tree content (for example under the service's own install-state directory, never inside the git-tracked tree). This record SHALL be captured once, before the first ownership or permission change is made, and SHALL NOT be overwritten by a later migration run once it exists. Recording and restoring SHALL operate on each path itself, never by following a symlink it is or contains, so a symlinked path's target is never the one whose ownership or permissions are read or changed on the symlink's behalf. The capture record SHALL have a defined schema (path, owning user, owning group, mode, ACL entries, and whether the path is a symlink), SHALL encode each path so it round-trips exactly, SHALL be captured atomically so an interrupted capture is never read as complete, SHALL carry an integrity check so a truncated or corrupted record is detected rather than silently trusted, and SHALL track which paths have already been captured so an interrupted capture can resume without re-capturing or duplicating entries.

#### Scenario: Pre-existing group ownership is recorded before migration changes it

- **WHEN** an existing install has a protected path with a non-default owning group, mode, or ACL already set by the author for their own reasons
- **THEN** migration records that path's owning user, owning group, mode, and ACL before changing any of them

#### Scenario: Off-repository grants are captured with the same treatment as repository paths

- **WHEN** migration changes the ACL on the OpenCode binary, an ancestor directory, an OpenCode XDG application directory, or the macOS secret-store env file
- **THEN** that path's pre-existing owning user, owning group, mode, and ACL SHALL be captured before the change, in the same durable record and with the same guarantees as a path under the novels repository

#### Scenario: A corrupted or truncated capture record is detected, not trusted

- **WHEN** the durable capture record is read before restoration and its integrity check does not pass
- **THEN** restoration SHALL treat the record as unusable rather than silently restoring from a partial or corrupted record
- **AND** SHALL report the integrity failure rather than proceeding

#### Scenario: A symlink is recorded and restored as a symlink, not through its target

- **WHEN** a protected path is a symlink
- **THEN** migration and uninstall SHALL record and later restore the symlink's own ownership and mode
- **AND** SHALL NOT follow the symlink to operate on its target

#### Scenario: Uninstall restores recorded metadata, not a fixed default

- **WHEN** uninstallation restores author-only ownership
- **THEN** each path SHALL be returned to the owning group, mode, and ACL state recorded before installation or migration changed it, not to a fixed default that may differ from what the author had before

### Requirement: Upgrade Migrates Ownership And Service Topology Idempotently

Upgrading an existing install SHALL re-own and re-permission every protected path from author-only ownership to the author-owned-plus-service-account-ACL model described above, without modifying file content and without data loss. Migration SHALL be safe to run more than once: running it again against an already-migrated install SHALL report no further changes and SHALL NOT fail. An interrupted migration SHALL leave the prior working install (author-owned, per-login service) functional and SHALL be resumable on a subsequent run. On macOS, because ACL inheritance applies only to paths created after an inheritable entry is set and is not retroactive to pre-existing content or to content moved in from elsewhere, migration SHALL apply the ACL grant directly (equivalent to a recursive `chmod -R +a`) to every existing path at migration time, in addition to setting the inheritable entry that covers paths created afterward.

#### Scenario: Upgrade re-permissions an existing install

- **WHEN** `setup.sh --upgrade` runs against an install that predates this change
- **THEN** the service account is created if it does not already exist
- **AND** every protected path's ACL grants are applied without altering file content
- **AND** the managed service is migrated from a per-login service to the service-account-owned service

#### Scenario: macOS migration retrofits existing content, not only future content

- **WHEN** migration runs on macOS against a series with existing chapters
- **THEN** every existing path SHALL receive the ACL grant directly, not only the inheritable entry applied to files created afterward

#### Scenario: Re-running migration is a no-op

- **WHEN** migration runs against an install that has already been migrated
- **THEN** migration reports no further changes
- **AND** migration does not fail

#### Scenario: An interrupted migration preserves the original metadata record

- **WHEN** migration is interrupted after recording pre-existing metadata but before every path has been converted
- **THEN** the original recorded metadata SHALL remain intact and unduplicated
- **AND** resuming migration SHALL convert only the paths not yet converted, using the same recorded metadata
- **AND** the prior per-login service SHALL remain functional until migration verifies completely

#### Scenario: Migration changes ownership and permissions without altering content

- **WHEN** migration converts a protected path's ownership and ACL
- **THEN** the path's byte content SHALL be unchanged, verified by content hash before and after

### Requirement: Uninstall Restores Full Author Ownership And Removes The Service Account

Uninstallation SHALL remove the service account's ACL grants from every protected path under the novels repository and from every off-repository grant named in this capability, restore each of those paths to the owning user, owning group, mode, and ACL state recorded under this capability's metadata-capture requirement, stop and remove the service-account-owned managed service, and — only once this capability's ownership-proof requirement confirms Novel Forge created it — delete the service account, the `novel-forge-status` group, and the service account's home or state directory. An account, group, or state directory that does not verify as Novel-Forge-owned SHALL be left in place instead of deleted. Uninstallation SHALL NOT remove any author content as part of this process, consistent with the framework's existing non-destructive uninstall guarantee, and SHALL operate symlink-safely as described in the metadata-capture requirement.

#### Scenario: Uninstall restores recorded ownership and permissions, not a fixed default

- **WHEN** uninstallation completes
- **THEN** every previously protected path, including every off-repository path this capability granted the service account access to, SHALL be restored to the owning user, owning group, mode, and ACL recorded before installation or migration changed it
- **AND** no ACL grant referencing the service account SHALL remain on any path

#### Scenario: Uninstall removes the service account it can prove it created

- **WHEN** uninstallation completes and the ownership-proof check confirmed Novel Forge created the service account
- **THEN** the service account SHALL no longer exist on the host

#### Scenario: Uninstall preserves content exactly while restoring metadata

- **WHEN** uninstallation restores recorded ownership, mode, and ACL state
- **THEN** every affected path's byte content SHALL be unchanged, verified by content hash before and after

#### Scenario: Uninstall preserves author content

- **WHEN** uninstallation runs without the explicit destructive novels-removal option
- **THEN** no manuscript, canon, or lore file SHALL be deleted
