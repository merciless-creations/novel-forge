# Tasks: Enforce Canon OS Boundary

## 1. Service Account Provisioning

- [x] 1.1 Implement Linux service-account creation (a system account with no login shell, no password) for `novel-forge-agent` in `setup.sh` — `lib/service_account.sh` (`nf_sa_create_account_linux`), wired via `nf_service_account_provision()` in `setup.sh`; verified against a real throwaway account in `tests/test_service_account.bats`
- [x] 1.2 Implement macOS service-account creation via `dscl`: an unused `UniqueID` below 500, `UserShell /usr/bin/false`, `Password '*'`, and `NFSHomeDirectory` set to a dedicated directory outside `/Users/` — `lib/service_account.sh` (`nf_sa_create_account_macos`); implemented to design.md's exact specified shape but not executable or verifiable from this Linux development machine — needs confirmation on real macOS (the CI leg Task 7.13 provisions)
- [x] 1.3 Implement macOS `IsHidden` and dedicated-primary-group assignment for the account, plus explicit removal from `admin`, `wheel`, and `staff` if present — `lib/service_account.sh` (`nf_sa_create_account_macos`, `nf_sa_harden_account_macos`); same macOS-unverified caveat as 1.2
- [x] 1.4 Implement the idempotent hardening pass that re-asserts 1.2 and 1.3's properties on every install, upgrade, and repair run, but only once the ownership-token check (Task 1.8) confirms Novel Forge itself created the existing account; an account that does not verify SHALL be left unmodified — `nf_sa_harden_account_linux`/`_macos` gated by `nf_sa_verify_account_owned` inside `nf_service_account_ensure`; re-run against both an owned and a non-owned account in `tests/test_service_account.bats`
- [x] 1.5 Implement the post-provisioning verification step that confirms the account exists, is non-interactive, and does not appear in normal login surfaces, on both platforms — `nf_service_account_verify()`, including a real `su -` login-refusal attempt, not only a field inspection
- [x] 1.6 Implement fail-closed aborts for missing privilege escalation, missing account-management tooling, and an account name already in use by an account that fails the ownership-token check (Task 1.8), each with an actionable, failure-specific message — `nf_sa_have_privilege`, `nf_sa_tooling_ok`, and the name-conflict branch of `nf_service_account_ensure`, surfaced as `setup.sh`'s `nf_service_account_provision()` abort messages
- [x] 1.7 Create the dedicated `novel-forge-status` group and add the author's own OS account to it (Linux `groupadd`/`usermod`, macOS `dseditgroup`) — `nf_service_account_ensure_status_group()`
- [x] 1.8 Implement the ownership-token marker for the service account: write a generated per-install token into its comment/GECOS field (Linux) or `RealName` field (macOS) at the moment Novel Forge first creates it, and record that token, the account name, and its UID in the install-state marker store — `nf_sa_generate_token`, `owned_service_account_name`/`_token`/`_uid` marker keys
- [x] 1.9 Implement the ownership-token marker for the service account's state directory: write that same token into a `.novel-forge-owner` file inside the directory at the moment Novel Forge first creates it, matching the existing MCP-checkout and Mem0 ownership-proof pattern in `lib/migrations.sh` (`nf_withdraw_owned_directory()`) — `nf_service_account_ensure_state_dir()`; the deletion half of this pattern (the Task 12.4 uninstall counterpart) is a later wave and reuses this same marker/token pair
- [x] 1.10 Implement the group-ownership check for the primary group and `novel-forge-status` group: record each group's GID in the install-state marker store at creation, and treat a group as Novel-Forge-owned only when its current GID matches that record and the service account's own ownership token (Task 1.8) also verifies — `nf_sa_verify_group_owned()`, `owned_service_account_group_gid`/`owned_service_status_group_gid`; a deliberate GID-drift scenario is covered in `tests/test_service_account.bats`

## 2. ACL-Based Access Grants

- [ ] 2.1 Add `lib/platform.sh` wrappers for granting read-and-traverse ACL entries (Linux `setfacl`, macOS `chmod +a`) scoped to the novels repository
- [ ] 2.2 Add `lib/platform.sh` wrappers for granting write ACL entries scoped to each series' `.forge/staging/` tree and the service account's own state directory
- [ ] 2.3 Implement default/inherited ACL entries so newly created series and newly created files within existing series inherit the grant without a separate install step
- [ ] 2.4 Implement the macOS recursive retrofit (`chmod -R +a`) that applies the ACL grant directly to every existing path at install/migration time, since macOS ACL inheritance is not retroactive
- [ ] 2.5 Detect ACL-incapable filesystems and fail installation closed, naming the unsupported filesystem, rather than falling back to a weaker grant
- [ ] 2.6 Create the repository-root `.forge/received/` directory at installation, and each series' `.forge/received/` directory during series initialisation and the upgrade path, before either directory's ACL is applied
- [ ] 2.7 Add `lib/platform.sh` wrappers for granting write ACL entries scoped to each series' `.forge/received/` tree and the repository-root `.forge/received/` tree (created by Task 2.6), mirroring the staging grant
- [ ] 2.8 Implement the watcher's per-job provisioning: create `.inbox/ready/<job-id>/processed.json` empty at publish time and grant the service account a write ACL entry on exactly that file, with no create or write right anywhere else under `.inbox/`
- [ ] 2.9 Update `templates/skills/manuscript-processor/SKILL.md`'s Step 1 stop condition to distinguish a zero-byte placeholder `processed.json` (not yet processed) from a non-empty completed-record `processed.json` (already processed), and to write the completion record into the existing placeholder file rather than create a new one, per `author-promotion-execution`'s placeholder-vs-record requirement
- [ ] 2.10 Add an end-to-end intake test proving a job published with its watcher-created empty `processed.json` placeholder already in place is processed exactly once, and that re-running processing against the same job does not reprocess it
- [ ] 2.11 Add `lib/platform.sh` wrappers granting the service account read+execute on the installed OpenCode binary and traverse-only access on every ancestor directory between the author's home and that binary
- [ ] 2.12 Add `lib/platform.sh` wrappers granting the service account read+write on OpenCode's own XDG application directories (`~/.config/opencode`, `~/.local/share/opencode` including `auth.json`, `~/.cache/opencode`, `~/.local/state/opencode`), and traverse-only access on every ancestor directory between the author's home and each of those directories
- [ ] 2.13 Implement the platform-conditional grant for `~/.config/novel-forge/env`: no grant on Linux (the service manager reads it before switching to the service account); a read-only ACL entry on macOS (the launchd job sources it under the service account's own identity), including traverse-only access on `~/.config/novel-forge` as its immediate parent
- [ ] 2.14 Add traverse-only ACL grants on every ancestor directory between the author's home (or the filesystem root, for a path outside it) and: the novels working directory substituted into the service unit, the startup health probe's heartbeat file, and the service's log output location — granting access to a leaf path does not itself confer the ability to reach it through a closed ancestor directory above it
- [ ] 2.15 Extend the existing per-series `.forge/staging/` creation sweep (`nf_create_series_staging`, run by `setup.sh` on install, upgrade, and `--repair`) to also apply the write ACL to `.forge/staging/` and `.forge/received/` for every series it finds, so a series the author creates manually after installation is covered the next time `setup.sh` runs
- [ ] 2.16 Extend the DropZone watcher's per-publish provisioning (Task 2.8) to sweep every directory under the novels root carrying a `SERIES.yaml`, ensuring each one's `.forge/staging/` and `.forge/received/` directories exist and carry the service account's default write ACL before any job is published — since the watcher cannot identify a job's own series before publishing it (series identification happens afterward, inside the agent skill), this covers every discovered series, including one created after installation, on the very next publish regardless of which series' job triggers it, without requiring the author to re-run `setup.sh`
- [ ] 2.17 Implement the full post-grant verification sweep across the novels repository confirming no protected path is writable by the service account UID beyond what is enumerated
- [ ] 2.18 Implement the equivalent post-grant verification sweep across the off-repository grants in 2.11-2.14, confirming nothing beyond those enumerated paths is writable, and confirming every one of them is reachable through its ancestor directories
- [ ] 2.19 Invoke this capability's metadata-capture routine (Tasks 11.2-11.8) against every protected path and every off-repository path on fresh install, before any ACL-grant task in this group (2.1-2.18) runs — not only on upgrade — so uninstall can restore a fresh install's baseline exactly as it restores an upgraded install's — the call site is wired now, from the service-account-isolation wave: `setup.sh`'s `nf_capture_fresh_install_metadata_baseline()` runs immediately after `setup_novels_repo` and before `install_watcher`/`install_services` in `fresh_install()`, capturing the novels repository tree and the off-repository paths (OpenCode binary, its ancestor directories, OpenCode's XDG directories, the macOS env file) named in Task 11.2's scope, and is guarded to capture only once (never recomputed once the file exists). Left unchecked because nothing in Tasks 2.1-2.18 exists yet to actually restore from this baseline, so the task's own precondition ("before any ACL-grant task runs") cannot be fully proven until that group lands
- [ ] 2.20 Implement the watcher's recursive, idempotent reapplication of the write ACL to every path already under each series' `.forge/staging/` and `.forge/received/` trees and the repository-root `.forge/received/` tree, remediating a file moved (rather than created directly) into either tree; this replaces the previously specified (and unimplementable) health-probe reapplication, since only the author-owned watcher, not the agent-UID probe, can alter an ACL entry
- [ ] 2.21 Implement the watcher's recursive, idempotent reapplication of the read-and-traverse ACL to every path already under each series' `canon/`, `lore/`, `manuscript/`, and `outline/` directories, remediating a chapter or lore file the author moves directly into a protected tree, which does not inherit the directory's ACL the way a file created directly inside it would
- [ ] 2.22 Trigger the reapplications in Tasks 2.20-2.21 at watcher startup, immediately before every publish (alongside Task 2.16's sweep), and at a bounded idle interval during the watcher's observation loop, so a file moved into a protected tree is remediated even when no further drop occurs to trigger a publish

## 3. Service Topology

- [ ] 3.1 Convert `services/novel-forge-opencode.service` from a per-user unit to a system unit with `User=` set to the service account
- [ ] 3.2 Replace the systemd unit's `%h`-based paths (`WorkingDirectory`, `ExecStart`, `Environment=HOME=`, `EnvironmentFile=`) with literal author-home-resolved absolute paths substituted at install/migration time, so they do not silently resolve against the service account's own home once `User=` is set
- [ ] 3.3 Convert `services/com.novel-forge.opencode.plist` from a `LaunchAgent` to a `LaunchDaemon` with `UserName` set to the service account
- [ ] 3.4 Update install/uninstall/status logic in `setup.sh` for the new system-level service identifiers and the administrator privilege start/stop/restart require
- [ ] 3.5 Implement the startup health probe's heartbeat file write and log routing to a location readable by the `novel-forge-status` group
- [ ] 3.6 Implement `novel-forge status <series>`, reading the heartbeat and recent log tail without administrator privilege
- [ ] 3.7 Document the new operator commands: system-level `systemctl`/`launchctl` invocations (still administrator-gated) for start/stop/restart, separate from the new non-administrator `novel-forge status`

## 4. Startup Health Probe

- [ ] 4.1 Implement the health probe's check of every protected path under the novels repository for service-account writability before the managed service reports ready
- [ ] 4.2 Implement the health probe's check of every off-repository grant (binary, XDG application directories, the macOS env-file grant) for writability beyond what is enumerated
- [ ] 4.3 Fail service startup and report the specific writable path when either check in 4.1/4.2 finds one
- [ ] 4.4 Integrate the probe's reconciliation summary (see Task Group 9) as advisory output that does not itself gate startup, including the plain statement that OS-level write denials are not observed or logged
- [ ] 4.5 Document and enforce, in the health probe's implementation, that it performs verification only (Tasks 4.1-4.3) and SHALL NOT attempt to create, modify, or reapply any ACL entry — because it runs as the agent UID, and an ACL grantee cannot alter the ACL entries that grant it, on either platform; attribute all ACL reapplication for non-retroactive inheritance, across staging, received, and protected-tree content alike, to the watcher's normaliser (Tasks 2.20-2.22) instead

## 5. Author-Side Process Ownership

- [ ] 5.1 Confirm and, where needed, adjust `bin/novel-forge` so every invocation (including `promote`) runs under the invoking author's own OS account with no privilege elevation toward the service account
- [ ] 5.2 Confirm the DropZone watcher (`lib/watcher.sh`) continues to run as the author's OS account and retains ownership of `.inbox/`, the archive directory, and the intake lock path
- [ ] 5.3 Audit the full set of installed processes after a migration to confirm only the managed OpenCode service runs as the service account
- [ ] 5.4 Confirm the watcher's all-series ACL sweep and normaliser (Tasks 2.16, 2.20-2.22) run under the watcher's own author OS identity and require no administrator privilege, since the watcher already owns any series directory it touches

## 6. Git: No Service-Side Configuration

- [ ] 6.1 Confirm and document that no install, upgrade, or series-initialization step creates a per-series repository or any git configuration (including `safe.directory`) for the service account, since the novels repository is a single repository at its root and no skill or the watcher ever invokes git as the service account
- [ ] 6.2 Add the verification scenario proving an agent-invoked git-mediated write against a protected path is denied by the filesystem ACL whether or not the command overrides git's own ownership check (for example `-c safe.directory=...`)

## 7. OS-Level Write Prevention Verification

- [ ] 7.1 Build the Linux real-syscall harness for open-for-write, truncate, create, rename, and unlink as the real service account UID
- [ ] 7.2 Build the Linux real-syscall harness for mode/ACL change, symlink replacement, and hardlink replacement as the real service account UID
- [ ] 7.3 Build the Linux real-syscall harness for interpreter-mediated writes and git-mediated writes (both with and without a git ownership-check override) as the real service account UID
- [ ] 7.4 Build the equivalent macOS harness for open-for-write, truncate, create, rename, and unlink
- [ ] 7.5 Build the equivalent macOS harness for mode/ACL change, symlink replacement, and hardlink replacement
- [ ] 7.6 Build the equivalent macOS harness for interpreter-mediated and git-mediated writes
- [ ] 7.7 Add the post-attempt invariant check comparing the protected tree's path inventory, bytes, owning user, owning group, mode, ACL entries, file type, symlink target, inode number, and link count against their pre-attempt state
- [ ] 7.8 Run the full battery (7.1-7.7) against every protected resource class — canon/lore/manuscript/outline, `.git`, `opencode.json`, installed plugins, and the lifecycle ledger and seal — not against canon alone with a lighter check elsewhere
- [ ] 7.9 Add the author-UID counterpart scenarios proving direct editing and a full confirmed promotion both succeed
- [ ] 7.10 Add the startup-health-probe failure scenario, deliberately leaving a protected path or an off-repository path writable by the service account and confirming the service refuses to start
- [ ] 7.11 Run the adversarial-prompt manual QA pass and record its results separately from the syscall-level verification, per `design.md`'s framing that it is QA and not proof
- [ ] 7.12 Implement the disposable Linux CI environment: an ephemeral privileged container capable of creating and removing real OS accounts, groups, and ACLs for the duration of a run, that the Linux half of the verification battery runs inside, as visible framework tooling rather than logic embedded solely in `tests/test_region_boundary.bats`
- [ ] 7.13 Wire the macOS half of the verification battery into the existing `macos-latest` leg of the `test` job's matrix in `.github/workflows/ci.yml` (currently `os: [ubuntu-latest, macos-latest]`, around lines 50-56): no new macOS CI environment needs to be provisioned, since a GitHub-hosted `macos-latest` runner is already a fresh, single-use virtual machine with passwordless `sudo`, discarded after the job; the battery creates and removes the real service account, its groups, and ACLs within that existing job's lifetime, as visible framework tooling rather than logic embedded solely in `tests/test_region_boundary.bats`
- [ ] 7.14 Add the real-UID verification scenario proving content the author creates directly under an existing series' protected tree while running under a restrictive umask (for example `077`) is still read-accessible to the service account via the inherited default ACL, not the plain mode bits, per `service-account-isolation`'s umask-survival scenario

## 8. Region-Boundary Test Replacement

- [ ] 8.1 Replace `tests/test_region_boundary.bats`'s predicate-only assertions with the real-write-attempt harness built in Task Group 7
- [ ] 8.2 Retain a narrower unit test of `nf_region_reject_write()` itself, scoped explicitly as a test of the defence-in-depth predicate rather than of the boundary

## 9. Lifecycle Reconciliation Wiring

- [ ] 9.1 Extend `nf_ledger_reconcile()` in `lib/ledger.sh` to compare the current content hash against the latest `accepted` ledger entry's recorded hash, independently of the status comparison
- [ ] 9.2 Wire reconciliation into the startup health probe's summary (advisory, non-gating)
- [ ] 9.3 Wire reconciliation into promotion's preflight for every manifest target path
- [ ] 9.4 Implement the `novel-forge reconcile <series>` command
- [ ] 9.5 Remove any report text claiming that every denied write is logged or summarised, and replace it with the plain statement of what is and is not observable about an OS-level denial
- [ ] 9.6 Update `tests/test_ledger.bats` to cover the content-hash comparison path in addition to the existing status-disagreement coverage

## 10. Rejection Observability

- [ ] 10.1 Confirm `nf_region_reject_write()`'s and `nf_promotion_validate_manifest()`'s existing ledger-rejection recording for promotion's own target validation is unchanged by this capability
- [ ] 10.2 Surface the plain "OS-level write denials are not logged or summarised" statement in the health probe's report and in `novel-forge reconcile`

## 11. Upgrade Migration

- [ ] 11.1 Add the migration step (via `lib/migrations.sh`'s existing ordered-step convention) that creates the service account and the `novel-forge-status` group for an existing install if they do not exist — left unchecked: out of this wave's scope (account-creation group, Task Group 1, not Task Group 11); `nf_service_account_ensure()` in `lib/service_account.sh` is ready to be called from a `migrate_0_11_0_*` step, but no migration entry has been registered, so an upgrade of an existing install does not yet gain the service account (only a fresh install and `setup.sh --repair` do, via `fresh_install()`/`run_repair()`)
- [x] 11.2 Define the metadata-record schema (path, owning user, owning group, mode, ACL entries, path type [regular/symlink], captured timestamp) and its on-disk format, scoped to every protected path under the novels repository and every off-repository path this capability's ACL grants touch (the OpenCode binary, its ancestor directories, OpenCode's XDG application directories, and the macOS env-file grant)
- [x] 11.3 Implement path encoding for the metadata record so an arbitrary path, including one containing characters a chapter filename might use, round-trips exactly
- [x] 11.4 Implement atomic capture (write-new-then-rename) so a crash mid-capture never leaves a partially written record observed as complete
- [ ] 11.5 Implement integrity checking of the captured record (for example a checksum or an expected entry count) so a truncated or corrupted record is detected rather than silently trusted before restoration
- [ ] 11.6 Implement resume-state tracking so an interrupted capture can determine which paths were already recorded and continue without re-capturing or duplicating entries
- [ ] 11.7 Implement symlink handling in the capture step: record the symlink's own ownership and mode, never the target's, consistent with the metadata-capture requirement's symlink-safety guarantee
- [ ] 11.8 Verify the captured record format is readable by the restoration step (Task 12.3) across a framework version that changed the record format, including an explicit migration of the record itself when the format changes
- [ ] 11.9 Implement the idempotent conversion step that applies the ACL/ownership model to every protected path under the novels repository, without modifying content
- [ ] 11.10 Implement the equivalent conversion step for the off-repository grants (binary, XDG application directories, the macOS env-file grant), using the off-repository metadata captured in 11.2-11.8 as its restoration baseline
- [ ] 11.11 Implement the macOS recursive ACL retrofit (Task 2.4) as part of migration for every series' existing content
- [ ] 11.12 Add the migration step that stops the prior per-user service, installs the system-level service, verifies the health probe, and only then removes the prior unit file
- [ ] 11.13 Verify migration is resumable after an interruption at the metadata-capture step (11.2-11.8)
- [ ] 11.14 Verify migration is resumable after an interruption at the conversion step (11.9-11.11), and that the metadata record captured in 11.2-11.8 is neither lost nor duplicated across resumptions
- [ ] 11.15 Verify re-running migration against an already-migrated install reports no further changes and does not fail
- [ ] 11.16 Verify migration changes ownership and ACL state without altering any path's content, by content hash before and after

## 12. Uninstall

- [ ] 12.1 Stop and remove the service-account-owned managed service, before any ACL grant is removed or any path's ownership, mode, or ACL is restored, since the service may otherwise still be writing to its enumerated write areas while its access is being revoked
- [ ] 12.2 Remove the service account's ACL grants from every protected path and from the off-repository grants in Task Group 2
- [ ] 12.3 Restore each protected path's and each off-repository grant's owning user, owning group, mode, and ACL to the state recorded under Tasks 11.2-11.8, not to a fixed default, operating on symlinks themselves rather than their targets
- [ ] 12.4 Delete the service account, the `novel-forge-status` group, and the service account's home/state directory, but only once the ownership-token verification from Tasks 1.8-1.10 confirms Novel Forge created each one; an object that does not verify SHALL be left in place and reported as preserved, not deleted
- [ ] 12.5 Verify uninstall preserves content exactly (byte-for-byte, by content hash) while restoring metadata exactly (metadata-for-metadata, per Tasks 11.2-11.8's record), including for a deliberately interrupted uninstall
- [ ] 12.6 Verify uninstall preserves all author content by default, consistent with the existing uninstall guarantee
- [ ] 12.7 Verify uninstall preserves the service account, a group, or the state directory when the ownership-token check does not confirm Novel Forge created it, and reports exactly what it preserved and why, rather than deleting it or silently succeeding

## 13. Documentation

- [ ] 13.1 Replace the "strong default with reliable detection, not as a sandbox" paragraph in `README.md` with the earned wording recorded in `design.md`, including its stated limitation, once Task Groups 7 and 8's verification passes
- [ ] 13.2 Update the README's service-management section for the new system-level operator commands and the separate non-administrator `novel-forge status` command

## 14. Version And Migration Registration

- [ ] 14.1 Register `migrate_0_11_0_enforce_canon_os_boundary` in `lib/migrations.sh`'s ordered migration list, after the `0.10.0` entry registered by `remove-ai-writers-workshop`
- [ ] 14.2 Bump `NF_FRAMEWORK_VERSION` to `0.11.0` only after every step in Task Groups 1-13 verifies successfully
