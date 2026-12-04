## ADDED Requirements

### Requirement: Intake job isolation

Every accepted drop SHALL be assigned a freshly generated job identifier, and all work for that drop SHALL occur inside a directory named by that identifier. The job identifier MUST NOT be derived from the dropped filename, and the system MUST NOT compute any filesystem path by stripping a suffix from user-controlled input.

#### Scenario: Job directory is named independently of the source filename

- **WHEN** a file is accepted from the DropZone
- **THEN** the system generates a job identifier that is unique and contains only lowercase hexadecimal characters and hyphens
- **AND** all extraction output for that drop is written beneath the directory for that job identifier

#### Scenario: Adversarial filename cannot escape or collapse the job path

- **WHEN** a file named exactly `.zip`, `..zip`, or `../../etc.zip` is dropped into the DropZone
- **THEN** the system assigns a normal job identifier and processes the file within that job directory
- **AND** no directory outside the job directory is created, modified, or removed

#### Scenario: Empty derived name never reaches a removal command

- **WHEN** any intake code path computes a directory name from user-controlled input and that name resolves to the empty string
- **THEN** the system aborts the job with an error and performs no filesystem removal

### Requirement: Source archive preservation

The system SHALL retain the author's dropped file. The dropped file MUST be moved into a retained archive location before extraction begins, and MUST NOT be deleted on success, on failure, or on abort.

#### Scenario: Dropped file is retained after a successful import

- **WHEN** a drop is processed to completion without error
- **THEN** the original file is present in the archive directory with its original filename preserved
- **AND** the file is byte-identical to the file the author dropped

#### Scenario: Dropped file is retained after a failed import

- **WHEN** extraction or validation fails for a drop
- **THEN** the original file remains present in the archive directory
- **AND** the system does not delete it as part of cleanup

#### Scenario: Archive filename collision does not overwrite

- **WHEN** a file is dropped whose name matches a file already present in the archive directory
- **AND** the two files have different checksums
- **THEN** the system stores the new file under a non-colliding name that preserves the original name as a prefix
- **AND** neither the existing nor the new archived file is lost

### Requirement: Archive safety validation

Before extracting any container file, the system SHALL validate every entry against path-traversal and resource-exhaustion limits. Validation MUST parse complete entry paths rather than a whitespace-delimited token, so that entry names containing spaces are evaluated correctly.

#### Scenario: Traversal entry containing spaces is rejected

- **WHEN** an archive contains an entry named `../../my notes/evil.docx`
- **THEN** validation rejects the archive
- **AND** no entry from that archive is extracted

#### Scenario: Absolute path entry is rejected

- **WHEN** an archive contains an entry whose path begins with `/`
- **THEN** validation rejects the archive

#### Scenario: Symbolic link entry is rejected

- **WHEN** an archive contains an entry whose stored type is a symbolic link
- **THEN** validation rejects the archive

#### Scenario: Resource limits are enforced

- **WHEN** an archive declares a total uncompressed size above the configured maximum, an entry count above the configured maximum, or a compression ratio above the configured maximum
- **THEN** validation rejects the archive and names the limit that was exceeded

#### Scenario: Benign archive passes validation

- **WHEN** an archive contains only regular files with relative paths within the configured limits
- **THEN** validation accepts the archive and extraction proceeds

### Requirement: Atomic publication of extracted jobs

Extraction SHALL write to a temporary location that the reviewing agent does not observe, and the completed job SHALL become visible only through a single atomic rename. A partially extracted job MUST NOT be presented as ready.

#### Scenario: Partial extraction is never visible as ready

- **WHEN** the intake process is terminated during extraction
- **THEN** no job directory appears in the ready state
- **AND** the incomplete temporary directory is identifiable as incomplete on the next run

#### Scenario: Completed job appears in one step

- **WHEN** extraction and validation both succeed
- **THEN** the job becomes visible in the ready state via a single rename operation

### Requirement: Non-destructive handling of existing work

The system SHALL NOT remove, overwrite, or truncate any pre-existing staging directory or file that it did not create during the current job.

#### Scenario: Prior job directories are left intact

- **WHEN** a new drop is processed while earlier job directories exist in the staging area
- **THEN** every earlier job directory remains present and unmodified

#### Scenario: Recursive removal is confined to the current job

- **WHEN** the system performs any recursive removal during intake
- **THEN** the removal target is a path beneath the current job's temporary directory

### Requirement: Intake concurrency control

The system SHALL serialize intake processing with an exclusive lock, so that two drops occurring close together cannot interleave their filesystem operations. A stale lock left by a terminated process MUST be recoverable without manual intervention.

#### Scenario: Concurrent drops are serialized

- **WHEN** two files are dropped into the DropZone within the same second
- **THEN** the system processes them one at a time
- **AND** both drops produce their own complete job directory

#### Scenario: Stale lock is reclaimed

- **WHEN** a lock exists whose owning process is no longer running
- **THEN** the system reclaims the lock and continues processing

### Requirement: Accepted input formats

The system SHALL accept container archives in `.zip` form and SHALL also accept bare `.docx` and `.md` files dropped directly. A dropped file whose extension is not recognized SHALL be reported to the author rather than silently ignored.

#### Scenario: Bare document is accepted

- **WHEN** a single `.docx` file is dropped into the DropZone
- **THEN** the system creates a job containing that document
- **AND** the job reaches the ready state without requiring the author to zip the file

#### Scenario: Unrecognized file is reported, not ignored

- **WHEN** a file with an unsupported extension is dropped into the DropZone
- **THEN** the system notifies the author that the file was not processed and states the supported formats
- **AND** the file is left in place

#### Scenario: Extension matching does not treat a bare extension as a named file

- **WHEN** the dropped filename consists only of a recognized extension with no base name
- **THEN** the system rejects the file as unnamed and notifies the author

### Requirement: Job provenance record

Each job SHALL carry a machine-readable manifest recording the source filename, the source checksum, the list of extracted entries, the job identifier, timestamps for acceptance and completion, and the terminal outcome.

#### Scenario: Manifest is written for a successful job

- **WHEN** a job reaches the ready state
- **THEN** a manifest file exists in the job directory recording source filename, SHA-256 checksum of the source, extracted entry paths, job identifier, acceptance timestamp, completion timestamp, and outcome

#### Scenario: Manifest records failure cause

- **WHEN** a job fails validation or extraction
- **THEN** the manifest records the failure outcome and a machine-readable reason code

#### Scenario: Duplicate content is detected

- **WHEN** a dropped file has the same SHA-256 checksum as a previously archived source
- **THEN** the manifest records the prior job identifier as a duplicate reference
- **AND** the author is notified that the content was seen before

### Requirement: Failure quarantine

A job that fails SHALL be moved to a quarantine location rather than deleted, and the author SHALL be notified of the failure and the quarantine path.

#### Scenario: Failed job is preserved for inspection

- **WHEN** a job fails for any reason
- **THEN** the job's working directory is moved under the quarantine location
- **AND** the author receives a notification naming the failure reason and the quarantine path

#### Scenario: Quarantined jobs are not reprocessed automatically

- **WHEN** the watcher starts and quarantined jobs exist
- **THEN** the system does not automatically retry them

### Requirement: Notification delivery is decoupled from data safety

Durability of the author's content SHALL NOT depend on successful notification of the review agent. If notification fails, the job MUST remain in the ready state for later pickup.

#### Scenario: Notification failure leaves the job recoverable

- **WHEN** a job reaches the ready state and every attempt to notify the review agent fails
- **THEN** the job remains in the ready state
- **AND** the archived source file remains retained
- **AND** the author is notified that the content was saved but review could not be started
