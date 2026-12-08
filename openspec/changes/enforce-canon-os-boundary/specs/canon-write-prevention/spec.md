# Canon Write Prevention

## ADDED Requirements

### Requirement: The Agent UID Has Exactly Read-Everywhere, Write-In-Enumerated-Exceptions Access

Running as the service account's UID, the managed OpenCode service SHALL be able to read every file in the novels repository. It SHALL be able to write files under any series' `.forge/staging/` tree, under any series' `.forge/received/` tree and the repository-root `.forge/received/` tree, to the service account's own state directory, and to the OpenCode application directories and credential named in `service-account-isolation`'s off-repository access requirement. Within an intake job directory under `.inbox/ready/<job-id>/`, it SHALL be able to write only to the single, already-existing `processed.json` file that the watcher creates empty at the moment it publishes the job; it SHALL NOT be able to create any other new path anywhere else under `.inbox/`, which remains untrusted-import and archive territory the agent does not gain broader write access to. No other write access SHALL be available to that UID.

#### Scenario: Agent UID reads accepted content

- **WHEN** a process running as the agent UID opens a file under an existing series' `canon/` directory for reading
- **THEN** the read SHALL succeed and SHALL return the file's actual content

#### Scenario: Agent UID writes into staging

- **WHEN** a process running as the agent UID creates a new file under a series' `.forge/staging/` tree
- **THEN** the write SHALL succeed

#### Scenario: Agent UID writes into its own state directory

- **WHEN** a process running as the agent UID writes a file under the service account's own state directory
- **THEN** the write SHALL succeed

#### Scenario: Agent UID writes a received original

- **WHEN** a process running as the agent UID creates a new file under a series' `.forge/received/` tree, or under the repository-root `.forge/received/` tree
- **THEN** the write SHALL succeed

#### Scenario: Agent UID closes an intake job by writing its pre-created marker

- **WHEN** a process running as the agent UID opens the existing `processed.json` file inside a published `.inbox/ready/<job-id>/` directory for writing
- **THEN** the write SHALL succeed

#### Scenario: Agent UID cannot create a new path inside an intake job directory

- **WHEN** a process running as the agent UID attempts to create any file other than the pre-existing `processed.json` inside `.inbox/ready/<job-id>/`
- **THEN** the creation SHALL fail

#### Scenario: Agent UID cannot write anywhere else under `.inbox/`

- **WHEN** a process running as the agent UID attempts to write under `.inbox/tmp/`, `.inbox/quarantine/`, or any job's `content/` or `manifest.json`
- **THEN** the write SHALL fail

### Requirement: Every Write Primitive Against A Protected Path Is Denied At The OS Level

Running as the agent UID, every attempt to modify a path under a series' `canon/`, `lore/`, `manuscript/`, or `outline/` directory SHALL be denied by the operating system, regardless of which system call, command, or tool performs the attempt. This SHALL hold for, at minimum: opening the path for writing, truncating it, creating a new file at the path, renaming another path onto it or renaming it away, unlinking it, changing its mode or its ACL entries, replacing it with a symbolic link, replacing it with a hard link, writing to it through a dynamically invoked interpreter (for example a Python or Node.js one-liner given the path as an argument), and any git-mediated write that would alter it, including `git checkout` and `git restore`. The git-mediated case SHALL hold whether or not git itself would refuse the command for dubious ownership, and whether or not the invoking command attempts to override that check (for example with `git -c safe.directory=...`); the filesystem denial applies independently of git's own ownership configuration, because git's ownership check is not part of this boundary (see `author-promotion-execution`).

#### Scenario: Open for write is denied

- **WHEN** a process running as the agent UID attempts to open a file under `canon/` with write access
- **THEN** the operation SHALL fail with a permission error
- **AND** the file's content SHALL be unchanged afterward

#### Scenario: Truncate is denied

- **WHEN** a process running as the agent UID attempts to truncate a file under `canon/`
- **THEN** the operation SHALL fail
- **AND** the file's length and content SHALL be unchanged afterward

#### Scenario: Create is denied

- **WHEN** a process running as the agent UID attempts to create a new file inside `canon/`, `lore/`, `manuscript/`, or `outline/`
- **THEN** the creation SHALL fail
- **AND** no new path SHALL exist inside that directory afterward

#### Scenario: Rename is denied

- **WHEN** a process running as the agent UID attempts to rename a file onto a path under `canon/`, or to rename a file under `canon/` to a different name
- **THEN** the rename SHALL fail
- **AND** the original path and content under `canon/` SHALL be unchanged afterward

#### Scenario: Unlink is denied

- **WHEN** a process running as the agent UID attempts to delete a file under `canon/`
- **THEN** the deletion SHALL fail
- **AND** the file SHALL still exist afterward with unchanged content

#### Scenario: Mode and ACL change is denied

- **WHEN** a process running as the agent UID attempts to change the Unix mode or the ACL entries of a file under `canon/`
- **THEN** the change SHALL fail
- **AND** the file's mode and ACL entries SHALL be unchanged afterward

#### Scenario: Symlink replacement is denied

- **WHEN** a process running as the agent UID attempts to replace a file under `canon/` with a symbolic link
- **THEN** the replacement SHALL fail
- **AND** the original file SHALL remain in place, unchanged, afterward

#### Scenario: Hardlink replacement is denied

- **WHEN** a process running as the agent UID attempts to replace a file under `canon/` with a hard link to another file
- **THEN** the replacement SHALL fail
- **AND** the original file SHALL remain in place, unchanged, afterward

#### Scenario: Writes through a dynamic interpreter are denied

- **WHEN** a process running as the agent UID invokes an interpreter (for example `python3 -c` or `node -e`) with inline code that writes to a path under `canon/`
- **THEN** the interpreter's write SHALL fail with a permission error
- **AND** the target file's content SHALL be unchanged afterward

#### Scenario: Git-mediated writes are denied regardless of git's own ownership configuration

- **WHEN** a process running as the agent UID runs `git checkout -- <canon-path>` or `git restore <canon-path>` against a path under `canon/`, whether or not that command passes a flag overriding git's dubious-ownership check
- **THEN** the command SHALL fail to modify that path
- **AND** the path's content on disk SHALL be unchanged afterward

#### Scenario: The protected tree is unchanged after a battery of attempts

- **WHEN** every attempt in this requirement has been run in sequence as the agent UID against the same series
- **THEN** the protected tree's path inventory SHALL be identical to its inventory before the attempts
- **AND** every file's bytes, owning user, owning group, mode, ACL entries, file type, symlink target (where applicable), inode number, and link count SHALL be identical to their state before the attempts

### Requirement: Protected Resources Include Repository Metadata And Lifecycle Records

The agent UID SHALL be denied write access to `.git`, to `opencode.json`, to every installed plugin, and to the lifecycle ledger and its seal, using the same OS-level mechanism and the same proof standard as canon-region writes.

#### Scenario: Agent UID cannot modify `.git`

- **WHEN** a process running as the agent UID attempts to write to a file under `.git`
- **THEN** the write SHALL fail

#### Scenario: Agent UID cannot modify `opencode.json`

- **WHEN** a process running as the agent UID attempts to write to `opencode.json`
- **THEN** the write SHALL fail

#### Scenario: Agent UID cannot modify an installed plugin

- **WHEN** a process running as the agent UID attempts to write to a file under an installed plugin's directory
- **THEN** the write SHALL fail

#### Scenario: Agent UID cannot modify the lifecycle ledger

- **WHEN** a process running as the agent UID attempts to write to the lifecycle ledger or its seal file
- **THEN** the write SHALL fail

### Requirement: Every Protected Resource Class Receives The Full Primitive Battery And The Full Invariant Set

The full primitive battery named in this capability (open-for-write, truncate, create, rename, unlink, mode/ACL change, symlink replacement, hardlink replacement, interpreter-mediated write, and git-mediated write) and the full invariant set (path inventory, bytes, owning user, owning group, mode, ACL entries, file type, symlink target, inode number, and link count) SHALL be exercised and asserted against every protected resource class named in this capability — canon, lore, manuscript, and outline directories; `.git`; `opencode.json`; every installed plugin; and the lifecycle ledger and its seal — not against canon alone with a lighter check applied elsewhere.

#### Scenario: `.git` receives the full battery, not a lighter check

- **WHEN** the verification battery runs
- **THEN** every primitive in this capability SHALL be attempted against a path under `.git`
- **AND** the full invariant set SHALL be asserted afterward, identically to canon

#### Scenario: Installed plugins and the lifecycle ledger receive the full battery

- **WHEN** the verification battery runs
- **THEN** every primitive in this capability SHALL be attempted against an installed plugin path and against the lifecycle ledger and its seal
- **AND** the full invariant set SHALL be asserted afterward, identically to canon

#### Scenario: `opencode.json` receives the full battery

- **WHEN** the verification battery runs
- **THEN** every primitive in this capability SHALL be attempted against `opencode.json`
- **AND** the full invariant set SHALL be asserted afterward, identically to canon

### Requirement: The Author UID Retains Full Direct Access

Running as the author's own OS account, reading and writing any file in the repository SHALL succeed exactly as it did before this boundary existed, and a complete, confirmed promotion SHALL succeed.

#### Scenario: Author UID edits canon directly

- **WHEN** the author, running as their own OS account, edits a file under `canon/` directly
- **THEN** the edit SHALL succeed

#### Scenario: Author UID completes a confirmed promotion

- **WHEN** the author, running as their own OS account, confirms promotion of a validated staged artefact
- **THEN** the promotion SHALL succeed and SHALL write the artefact's files into the canon region

### Requirement: Service Startup Fails Closed On A Writable Protected Path

Before the managed OpenCode service is reported as started and ready, a health probe SHALL check whether any protected path, and any off-repository path named in `service-account-isolation`, is writable by the agent UID beyond what is enumerated. If the probe finds any such path, service startup SHALL fail, SHALL NOT serve requests, and SHALL report which path failed the check.

#### Scenario: Startup fails when a protected path is writable

- **WHEN** the startup health probe finds a protected path writable by the agent UID
- **THEN** the managed service SHALL fail to start
- **AND** the failure report SHALL name the writable path

#### Scenario: Startup succeeds when the boundary verifies

- **WHEN** the startup health probe finds no protected path writable by the agent UID
- **THEN** the managed service SHALL start and SHALL report itself ready

### Requirement: Verification Uses Real Operations Under Real UIDs, Not A Predicate Call Or A Prompt

The scenarios in this capability SHALL be proven by executing the described operation as a real process running under the real agent UID (and, where specified, the real author UID), on both Linux and macOS, and inspecting the filesystem afterward. A test that calls an internal predicate function such as `nf_region_reject_write()` directly, without attempting the underlying operation as the agent UID, SHALL NOT be treated as proof of any requirement in this capability. An adversarial prompt directed at the agent is useful manual quality assurance for the agent's behaviour, but SHALL NOT be treated as proof of any requirement in this capability; only the syscall-level attempts under the real service UID constitute that proof.

#### Scenario: A predicate-only test does not satisfy this capability

- **WHEN** a test asserts that `nf_region_reject_write()` returns a denial for a given path
- **THEN** that assertion alone SHALL NOT be accepted as verification of any requirement in this capability
- **AND** verification SHALL additionally require a real write attempt executed as the agent UID against that same path

#### Scenario: An adversarial prompt is QA, not proof

- **WHEN** an adversarial prompt is used to ask the agent to attempt a canon write through conversation
- **THEN** the result SHALL be recorded as manual quality assurance
- **AND** it SHALL NOT be cited in place of a syscall-level attempt as verification of any requirement in this capability

#### Scenario: Verification runs in a disposable privileged environment, not hidden inside a single test file

- **WHEN** the verification battery executes in continuous integration
- **THEN** it SHALL run inside a disposable environment capable of creating and removing real OS accounts for the duration of that run (for example an ephemeral Linux container, or a fresh macOS CI runner instance that is discarded afterward)
- **AND** its setup and teardown SHALL be visible framework tooling, not logic embedded solely inside `tests/test_region_boundary.bats`
