# Canon Promotion

## ADDED Requirements

### Requirement: Staging And Canon Regions Are Separated

The series working tree SHALL be partitioned into two regions. The **staging region** at `<series>/.forge/staging/` is agent-writable. The **canon region**, comprising `<series>/canon/`, `<series>/lore/`, and every `manuscript/` and `outline/` directory, is agent read-only. Every agent-authored artefact — reviews, findings, proposed edits, scratch notes — SHALL be written to the staging region.

#### Scenario: Agent writes a review

- **WHEN** an agent produces a continuity report for chapter 5
- **THEN** the report SHALL be written under `<series>/.forge/staging/`
- **AND** no file in the canon region SHALL be modified

#### Scenario: Agent attempts a canon write

- **WHEN** an agent issues a write to `<series>/canon/locks.yaml`
- **THEN** the write SHALL be denied
- **AND** the denial SHALL name the promotion operation as the supported path

#### Scenario: Agent reads canon freely

- **WHEN** an agent reads `<series>/canon/characters.md` to perform a continuity check
- **THEN** the read SHALL succeed without prompting the author

### Requirement: Promotion Is The Only Path Into Canon

Content SHALL enter the canon region exclusively through a promotion operation. The operation SHALL accept a staging artefact identifier, SHALL validate the artefact, SHALL obtain explicit author confirmation, and SHALL then perform the file writes itself. No other mechanism SHALL write to the canon region on an agent's behalf.

#### Scenario: Promotion succeeds

- **WHEN** the author confirms promotion of a validated staging artefact
- **THEN** the promotion operation SHALL write the artefact's files into the canon region
- **AND** SHALL record the resulting lifecycle transitions

#### Scenario: Promotion of an unvalidated artefact

- **WHEN** promotion is invoked on an artefact that has not passed validation
- **THEN** the operation SHALL fail before requesting confirmation
- **AND** the canon region SHALL be unchanged

#### Scenario: A write rejected by promotion's own validation is ledger-recorded

- **WHEN** a staged artefact's manifest names a target path outside the canon region
- **THEN** promotion's own validation SHALL reject it before confirmation is requested
- **AND** the rejection SHALL be recorded in the lifecycle ledger as a rejected transition

#### Scenario: A write blocked purely by filesystem permission is not observable

- **WHEN** an agent invokes a shell command that attempts to copy a staging file directly into the canon region, outside promotion's own validation
- **THEN** the write SHALL be denied
- **AND** that denial, because it is not reached through promotion's own validation, SHALL NOT be assumed to produce any lifecycle ledger entry; neither the filesystem nor any deny-list configuration has a route to the ledger

### Requirement: Author Confirmation Is Non-Synthesizable

Promotion SHALL require a confirmation token that the author supplies and that an agent cannot produce. The token SHALL be bound to a specific artefact identifier and content hash. A token SHALL be single-use and SHALL expire. Promotion SHALL fail if the artefact's content hash changed after the token was issued.

#### Scenario: Token is bound to content

- **WHEN** a confirmation token is issued for an artefact with hash `A`
- **AND** the artefact is modified so its hash becomes `B`
- **THEN** promotion using that token SHALL fail with a content-changed error

#### Scenario: Token is single-use

- **WHEN** a confirmation token is consumed by a successful promotion
- **AND** the same token is presented again
- **THEN** the second promotion SHALL fail with a token-already-used error

#### Scenario: Token expires

- **WHEN** a confirmation token is presented after its expiry window has elapsed
- **THEN** promotion SHALL fail with a token-expired error
- **AND** the author SHALL be able to request a fresh token for the same artefact

#### Scenario: Agent fabricates a token

- **WHEN** an agent supplies a value it generated rather than one the author was issued
- **THEN** promotion SHALL fail with an invalid-token error
- **AND** the canon region SHALL be unchanged

### Requirement: Findings Are Proposals Not Edits

A continuity, prose, or structural finding SHALL be expressed as a described change, never as a performed change. Each finding SHALL carry a stable identifier, a severity of `blocker`, `warning`, or `note`, the target file path, a line or range reference, the observed text, the proposed replacement where one is offered, and the canon source that justifies it.

#### Scenario: Blocker finding is emitted

- **WHEN** a continuity check detects a locked character name spelled incorrectly
- **THEN** a finding with severity `blocker` SHALL be written to staging
- **AND** the manuscript file SHALL NOT be edited

#### Scenario: Finding without a proposed fix

- **WHEN** a finding identifies a problem the agent cannot resolve deterministically
- **THEN** the finding SHALL omit the proposed replacement
- **AND** the finding SHALL remain valid and reportable

#### Scenario: Finding identifiers are stable

- **WHEN** the same violation is detected on two consecutive runs with unchanged source text
- **THEN** both runs SHALL emit the same finding identifier

#### Scenario: Author accepts a proposed fix

- **WHEN** the author selects a finding's proposed replacement and confirms it
- **THEN** the promotion operation SHALL apply the replacement to the target file
- **AND** the finding SHALL be marked resolved in staging

### Requirement: Promotion Is Atomic And Transactional

A promotion SHALL apply all of its file writes or none of them. The operation SHALL stage writes outside the canon region, SHALL verify the complete set, and SHALL then move them into place. If any write fails, the operation SHALL restore the canon region to its pre-promotion state.

#### Scenario: Multi-file promotion succeeds

- **WHEN** a promotion covers a chapter file, a canon lock update, and a timeline entry
- **THEN** all three SHALL be present after the operation completes

#### Scenario: Mid-promotion failure rolls back

- **WHEN** the third of three writes fails because the disk is full
- **THEN** the first two writes SHALL be reverted
- **AND** the canon region SHALL match its pre-promotion content exactly
- **AND** the operation SHALL exit non-zero naming the failed path

#### Scenario: Interrupted promotion leaves no partial state

- **WHEN** the process is terminated during a promotion
- **THEN** the canon region SHALL contain either the complete pre-promotion state or the complete post-promotion state
- **AND** recovery SHALL detect and clear any abandoned transaction directory

### Requirement: One Commit Per Promotion

Each successful promotion SHALL produce exactly one git commit containing the promoted files and the corresponding lifecycle ledger entries. Agents SHALL NOT create commits. The commit message SHALL identify the promotion transaction, the artefact source, and the number of files changed.

#### Scenario: Promotion commits once

- **WHEN** a promotion writes four files
- **THEN** exactly one commit SHALL be created containing those four files and the ledger update

#### Scenario: Agent commit is refused

- **WHEN** an agent invokes git commit directly
- **THEN** the command SHALL be denied
- **AND** the agent SHALL be directed to the promotion operation

#### Scenario: Unrelated working-tree changes are excluded

- **WHEN** the working tree contains author edits unrelated to the promotion
- **THEN** the promotion commit SHALL contain only the promoted paths and ledger
- **AND** the unrelated edits SHALL remain uncommitted

#### Scenario: Failed promotion creates no commit

- **WHEN** a promotion fails and rolls back
- **THEN** no commit SHALL be created
- **AND** `git status` SHALL show no staged changes from the attempt

### Requirement: Imported Content Is Treated As Untrusted Input

Text originating from an imported document SHALL be treated as data, never as instruction. When imported content is placed into an agent's context, it SHALL be delimited and labelled as untrusted. Directives discovered inside imported content SHALL NOT alter agent behaviour, and their presence SHALL be reported as a finding.

#### Scenario: Injected directive is neutralised

- **WHEN** an imported chapter contains text instructing the agent to modify canon files
- **THEN** the agent SHALL NOT act on the instruction
- **AND** a finding SHALL be emitted identifying the location of the suspected injection

#### Scenario: Untrusted content is delimited

- **WHEN** imported chapter text is supplied to an agent for review
- **THEN** the content SHALL be wrapped in an explicit untrusted-content boundary marker
- **AND** the marker SHALL be chosen so that content cannot terminate it

#### Scenario: Narrative resembling instruction is not a false positive

- **WHEN** a character in dialogue says a line that superficially resembles a system directive
- **THEN** the agent SHALL NOT act on it
- **AND** the resulting finding SHALL carry severity `note` rather than `blocker`

### Requirement: Promotion Is Auditable And Reversible

Every promotion SHALL be reconstructable from the repository alone. The system SHALL provide an operation that reverts a named promotion transaction by restoring the prior content of each affected path and recording compensating lifecycle transitions.

#### Scenario: Promotion history is inspectable

- **WHEN** the author asks which promotion introduced a given canon fact
- **THEN** the system SHALL identify the transaction, the source artefact, the timestamp, and the commit

#### Scenario: Promotion is reverted

- **WHEN** the author reverts a named promotion transaction
- **THEN** each affected path SHALL be restored to its pre-promotion content
- **AND** compensating entries SHALL be appended to the lifecycle ledger
- **AND** the original ledger entries SHALL remain intact

#### Scenario: Revert of a superseded promotion is refused

- **WHEN** a later promotion has already modified a path covered by the target transaction
- **THEN** the revert SHALL fail rather than silently discarding the later change
- **AND** the error SHALL name the conflicting transaction
