# Lifecycle Reconciliation

## ADDED Requirements

### Requirement: Reconciliation Compares Recorded Content Hash, Not Only Status

Reconciling a document against the lifecycle ledger SHALL compare two things independently: the document's front-matter status against the ledger's latest recorded state for that path, and, when the ledger's latest recorded state for that path is `accepted`, the document's current content hash against the content hash recorded in that ledger entry. A status match alone SHALL NOT be reported as full agreement if the content hash does not also match.

#### Scenario: Status and content both agree

- **WHEN** a document's front-matter status matches the ledger's latest recorded state for its path
- **AND** the document's current content hash matches the content hash recorded in that ledger entry
- **THEN** reconciliation SHALL report agreement

#### Scenario: Status agrees but content has drifted

- **WHEN** a document's front-matter status matches the ledger's latest recorded `accepted` state for its path
- **AND** the document's current content hash does not match the content hash recorded in that ledger entry
- **THEN** reconciliation SHALL report a content drift
- **AND** the report SHALL include both the recorded hash and the current hash

#### Scenario: Status disagreement is still reported

- **WHEN** a document's front-matter status does not match the ledger's latest recorded state for its path
- **THEN** reconciliation SHALL report the disagreement naming both values
- **AND** reconciliation SHALL NOT prefer either value as correct

### Requirement: Reconciliation Runs At Named Production Call Sites

Reconciliation SHALL run at the following points, and at no other undocumented point:

1. As part of the managed service's startup health probe, across every document in every series, reported in the probe's summary. A reconciliation finding at this call site SHALL NOT, by itself, prevent the service from starting; only the OS-level access verification gates startup.
2. As part of promotion's preflight, for every path a staged artefact's manifest will touch, before artefact validation proceeds.
3. On demand, through a `novel-forge reconcile <series>` command that reports the full-series reconciliation result to the author.

#### Scenario: Health probe reports drift without blocking startup

- **WHEN** the startup health probe finds a content drift on an accepted document
- **AND** the OS-level access verification otherwise passes
- **THEN** the managed service SHALL start
- **AND** the drift SHALL appear in the probe's summary report

#### Scenario: Promotion preflight surfaces prior drift

- **WHEN** promotion's preflight reconciles a manifest target path that has drifted from its last recorded ledger entry
- **THEN** the author SHALL be shown the drift before confirming the promotion

#### Scenario: On-demand reconciliation is available

- **WHEN** the author runs `novel-forge reconcile <series>`
- **THEN** the command SHALL report the reconciliation result for every tracked document in that series

### Requirement: Normal Direct Author Editing Is Never Blocked By Reconciliation

Reconciliation SHALL be a reporting mechanism, not a gate on the author's own direct edits. No requirement in this capability SHALL be read as preventing the author from editing an accepted file directly; a drift that reconciliation reports as a result of such an edit SHALL be informational only.

#### Scenario: Author's direct edit is not blocked

- **WHEN** the author directly edits an accepted canon file outside of the promotion operation
- **THEN** the edit SHALL succeed
- **AND** the resulting content drift SHALL be reported by reconciliation without blocking the edit, a future promotion, or service startup

### Requirement: An OS-Level Write Denial Is Not An Application-Observable Event; Promotion's Own Rejections Remain Ledger-Recorded

The operating system returning a permission error to a denied write does not, by itself, produce any application-level record — no log entry, no ledger entry, nothing an author or the health probe can read. No requirement in this capability or in `canon-write-prevention` SHALL be read as promising that every denied write is logged or summarised; this capability makes no such claim, and withdraws the claim an earlier draft of this design made.

What SHALL continue to be true, because it is already implemented and does not depend on observing a kernel-level denial: a write that reaches promotion's own target-validation step and is rejected there (for example, a staged manifest naming a path outside the canon region) SHALL continue to be recorded as a `rejected` entry in the lifecycle ledger, exactly as `nf_region_reject_write()` and `nf_promotion_validate_manifest()` already do in production today. This is a narrower guarantee than logging every denied write: it covers only writes attempted through the promotion code path's own validation, not an arbitrary shell command or interpreter write blocked purely by filesystem permission, which this capability does not and cannot observe.

#### Scenario: An OS-level denial produces no application record

- **WHEN** a write to a protected path is denied by the operating system outside of promotion's own validation
- **THEN** no log entry and no lifecycle ledger entry SHALL be created as a direct result of that denial
- **AND** no report produced by this capability SHALL claim that one was

#### Scenario: A rejection inside promotion's own validation remains ledger-recorded

- **WHEN** a staged artefact's manifest names a target outside the canon region, or otherwise fails promotion's own validation before any OS-level write is attempted
- **THEN** that rejection SHALL be recorded as a `rejected` entry in the lifecycle ledger, as it already is today

#### Scenario: The health probe's and `novel-forge reconcile`'s reports state the limitation plainly

- **WHEN** the author reads the startup health probe's report or runs `novel-forge reconcile <series>`
- **THEN** the report SHALL state that OS-level write denials are not logged or summarised, rather than silently omitting them
