# Author Promotion Execution

## ADDED Requirements

### Requirement: Promotion Executes Under The Author's Own OS Identity

The promotion operation, invoked through `bin/novel-forge promote`, SHALL run as the author's own OS account in every case, never as the service account. No step of installation, upgrade, or normal operation SHALL grant the service account a temporary or conditional write ACL on any protected path in order to perform a promotion. There SHALL be no point in the promotion lifecycle at which the service account's write grant differs from its ordinary "staging, received, and its own state only" grant.

#### Scenario: Promotion runs as the author

- **WHEN** an author runs `novel-forge promote` from their own terminal session
- **THEN** the promotion process SHALL run under the author's own OS account
- **AND** the files it writes into canon SHALL be owned by the author's OS account afterward

#### Scenario: No promotion-time ACL change occurs

- **WHEN** a promotion begins, proceeds, and completes
- **THEN** the service account's ACL grants on every protected path SHALL be identical before, during, and after the promotion
- **AND** no step SHALL grant the service account write access to canon at any point during the promotion

#### Scenario: An agent-invoked promotion attempt still cannot write canon

- **WHEN** a process running as the agent UID invokes the promotion operation directly
- **THEN** any write the promotion operation attempts into a protected path SHALL be denied by the same OS-level grant that denies every other agent write
- **AND** the canon region SHALL be unchanged

### Requirement: Process Ownership Is Explicit Across The Author CLI, The Watcher, And The Managed Service

The author CLI (`bin/novel-forge`) SHALL run as the author's own OS account. The DropZone watcher SHALL run as the author's own OS account and SHALL retain ownership of `.inbox/`, the archive directory, and the intake lock path. The managed OpenCode service alone SHALL run as the service account.

#### Scenario: Watcher keeps author ownership of intake paths

- **WHEN** the DropZone watcher processes a dropped manuscript
- **THEN** `.inbox/`, the archive directory, and the intake lock path SHALL remain owned by the author's OS account
- **AND** the watcher process itself SHALL run as the author's OS account

#### Scenario: Watcher provisions the narrow per-job write grant it publishes

- **WHEN** the watcher publishes a new job at `.inbox/ready/<job-id>/`
- **THEN** it SHALL create an empty `processed.json` file as part of that same publish
- **AND** it SHALL grant the service account write access to exactly that one file, and to no other path in the job directory

#### Scenario: Watcher ensures its target series' staging and received ACL before publishing

- **WHEN** the watcher publishes a job for a series whose `.forge/staging/` or `.forge/received/` directory does not yet carry the service account's write ACL — for example, a series the author created after the last `setup.sh` run
- **THEN** the watcher SHALL ensure both directories exist and carry that ACL, idempotently and under its own author OS identity, before publishing the job
- **AND** this SHALL require no administrator privilege, per `service-account-isolation`'s requirement for a series created after installation

#### Scenario: Author CLI runs as the author

- **WHEN** the author runs any `novel-forge` subcommand
- **THEN** the command SHALL execute as the author's own OS account

#### Scenario: Only the managed service runs as the service account

- **WHEN** the full set of Novel Forge processes is inspected on a running install
- **THEN** the managed OpenCode service SHALL be the only process running as the service account
- **AND** the author CLI and the DropZone watcher SHALL be running as the author's OS account

### Requirement: A Pre-Created `processed.json` Placeholder Is Distinguished From A Completed Job Record

The `processed.json` file the watcher creates empty at publish time, so the service account can be granted a write ACL entry on it, SHALL NOT, by its mere existence, be treated by `manuscript-processor` as evidence that the job was already processed. An empty (zero-byte) `processed.json` SHALL be read as a placeholder awaiting the job's completion record. A `processed.json` containing a non-empty job-closure record SHALL be read as evidence the job was already processed, and `manuscript-processor` SHALL stop without reprocessing it. `manuscript-processor`'s stop condition — currently "if `processed.json` already exists, report that the job was handled earlier and stop" — SHALL be corrected to: if `processed.json` exists and is non-empty, stop; if it exists and is empty, proceed with processing and write the completion record into that existing file rather than creating a new one.

#### Scenario: An empty placeholder does not stop processing

- **WHEN** `manuscript-processor` begins a job whose `processed.json` exists and is empty
- **THEN** it SHALL proceed with processing that job as normal
- **AND** it SHALL write the completion record into the existing empty `processed.json` rather than creating a new file

#### Scenario: A completed record stops reprocessing

- **WHEN** `manuscript-processor` begins a job whose `processed.json` exists and is non-empty
- **THEN** it SHALL report the job as already handled and SHALL NOT reprocess it

#### Scenario: A job with a pre-created placeholder is processed exactly once end-to-end

- **WHEN** an intake job is published with its watcher-created empty `processed.json` already in place, and `manuscript-processor` is run against it, then run again against the same job
- **THEN** the first run SHALL process the job fully and SHALL write a non-empty completion record into `processed.json`
- **AND** the second run SHALL detect the non-empty record and SHALL stop without staging any new output

### Requirement: There Is One Repository At The Novels Root; The Service Account Receives No Git Configuration

The novels repository is a single git repository rooted at the novels directory; a series directory is a subdirectory of that one repository, not a repository of its own. No install, upgrade, or series-initialization step SHALL create a per-series repository or a per-series `safe.directory` entry, because no such per-series repository exists to trust.

The service account SHALL NOT receive any git configuration, including a `safe.directory` entry, because no skill and no part of the DropZone watcher ever invokes a git command as the service account, and the only code path that writes to canon through git — promotion — runs exclusively as the author under this capability's own first requirement. Git's dubious-ownership refusal is not relied upon as part of this boundary: a process can override that check for its own invocation (for example with `git -c safe.directory=...`), so even an agent process that invoked git directly would still be unable to write a protected path, because the filesystem ACL denies the write regardless of git's ownership configuration. Leaving the service account unconfigured for git costs it nothing beyond an occasional, harmless `fatal: detected dubious ownership` message if an agent process attempts a git command on its own initiative; such a command is denied the same way any other write would be denied, and a read-only git command simply fails with that message instead of succeeding, which is a safe degradation rather than a defect.

#### Scenario: The novels repository has exactly one `.git` directory

- **WHEN** the novels repository is inspected after installation
- **THEN** exactly one `.git` directory SHALL exist, at the novels root
- **AND** no series subdirectory SHALL have its own `.git` directory created by the framework

#### Scenario: The service account has no git configuration

- **WHEN** the service account's git configuration is inspected
- **THEN** it SHALL contain no `safe.directory` entry and no other repository-specific configuration

#### Scenario: An agent-invoked git write is still denied regardless of ownership configuration

- **WHEN** a process running as the agent UID runs a git command that would write to a protected path, whether or not that command overrides git's own ownership check
- **THEN** the write SHALL fail
- **AND** the path's content on disk SHALL be unchanged afterward

#### Scenario: An agent-invoked read-only git command may be refused for dubious ownership, and that refusal is harmless

- **WHEN** a process running as the agent UID runs a read-only git command (such as `git log`) against the novels repository without any service-account git configuration
- **THEN** git MAY refuse the command for dubious ownership
- **AND** that refusal SHALL NOT be treated as a defect, because the agent's read access to the same content is already available directly through the filesystem
