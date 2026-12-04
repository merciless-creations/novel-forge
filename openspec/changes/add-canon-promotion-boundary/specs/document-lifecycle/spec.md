# Document Lifecycle

## ADDED Requirements

### Requirement: Four Document States

Every manuscript and canon document in a series SHALL carry exactly one lifecycle state drawn from a closed set: `imported`, `proposed`, `accepted`, `superseded`. No other value is valid. A document whose state cannot be determined SHALL be treated as `imported` and SHALL NOT be used as a source of truth.

- `imported` — content originated outside the repository and has not been reviewed by the author. Untrusted.
- `proposed` — an agent or the author has produced a candidate change that awaits author decision. Not authoritative.
- `accepted` — the author has explicitly approved this content. Authoritative.
- `superseded` — previously accepted content that a later accepted document replaced. Retained for history, never consulted for current truth.

#### Scenario: Valid state is recorded

- **WHEN** a document carries `status: accepted` in its front matter
- **THEN** the system SHALL treat the document as authoritative for continuity checks

#### Scenario: Unknown state value

- **WHEN** a document carries a `status` value outside the closed set, such as `status: final`
- **THEN** validation SHALL report an error identifying the file and the invalid value
- **AND** the document SHALL be treated as `imported` until corrected

#### Scenario: Missing state

- **WHEN** a document has front matter but no `status` field
- **THEN** the document SHALL be treated as `imported`
- **AND** validation SHALL report a warning requesting an explicit status

### Requirement: Authority Derives From Status

Source-of-truth precedence SHALL be determined by document status first and document kind second. An `imported` or `proposed` document SHALL NOT outrank an `accepted` document of any kind. Within a single status tier, precedence SHALL follow document kind in the order: manuscript, outline, lore, canon file.

#### Scenario: Draft manuscript conflicts with accepted canon

- **WHEN** a manuscript in `imported` state states a character's rank as Lieutenant
- **AND** `canon/locks.yaml` in `accepted` state locks that character's rank as Captain
- **THEN** the canon lock SHALL win
- **AND** the conflict SHALL be reported as a finding against the manuscript

#### Scenario: Accepted manuscript conflicts with accepted canon

- **WHEN** an `accepted` manuscript contradicts an `accepted` canon lock
- **THEN** the manuscript SHALL win per the within-tier kind ordering
- **AND** the system SHALL report the canon file as stale and requiring author attention

#### Scenario: Superseded content is ignored

- **WHEN** a document in `superseded` state contains a fact relevant to a continuity check
- **THEN** the system SHALL NOT use that document as a source of truth
- **AND** the system SHALL NOT report a conflict between superseded and accepted content

### Requirement: Legal State Transitions

The system SHALL permit only the following transitions: `imported` to `proposed`, `imported` to `accepted`, `proposed` to `accepted`, `proposed` to `imported`, and `accepted` to `superseded`. Any other transition SHALL be rejected. Transitions into `accepted` SHALL require explicit author confirmation as specified by the `canon-promotion` capability.

#### Scenario: Author accepts an imported chapter

- **WHEN** the author confirms promotion of a chapter in `imported` state
- **THEN** the chapter SHALL transition to `accepted`
- **AND** the transition SHALL be recorded in the lifecycle ledger

#### Scenario: Illegal transition is refused

- **WHEN** an operation attempts to move a document from `superseded` directly to `accepted`
- **THEN** the operation SHALL fail with a non-zero exit status
- **AND** the document SHALL remain in `superseded`
- **AND** the error SHALL name both the attempted source and target states

#### Scenario: Agent cannot self-accept

- **WHEN** an agent attempts to set `status: accepted` by writing front matter directly
- **THEN** the write SHALL be rejected by the canon region boundary
- **AND** the agent SHALL be directed to the promotion operation instead

### Requirement: Supersession Is Explicit And Linked

When an accepted document is replaced, the system SHALL set the prior document's state to `superseded` and SHALL record the identifier of the superseding document. A `superseded` document without a forward link SHALL be reported as an integrity error.

#### Scenario: Revision supersedes prior accepted chapter

- **WHEN** a revised chapter 7 is promoted to `accepted`
- **AND** an earlier chapter 7 was already `accepted`
- **THEN** the earlier chapter SHALL transition to `superseded`
- **AND** the earlier chapter SHALL record a `superseded_by` reference to the new document identifier

#### Scenario: Dangling supersession is detected

- **WHEN** a document is in `superseded` state with no `superseded_by` value
- **THEN** validation SHALL report an integrity error naming the file

### Requirement: Lifecycle Ledger

The system SHALL maintain an append-only ledger at `<series>/.forge/lifecycle.jsonl` recording every state transition. Each entry SHALL contain the document path, the document content hash, the prior state, the new state, an ISO 8601 UTC timestamp, the actor that requested the transition, and the confirmation reference where author confirmation was required. The ledger SHALL be committed to git alongside the documents it describes.

#### Scenario: Transition is recorded

- **WHEN** a chapter transitions from `imported` to `accepted`
- **THEN** a single ledger line SHALL be appended containing path, hash, `imported`, `accepted`, timestamp, actor, and confirmation reference

#### Scenario: Ledger is append-only

- **WHEN** an operation attempts to rewrite or truncate existing ledger lines
- **THEN** the operation SHALL fail
- **AND** the existing ledger contents SHALL remain byte-identical

#### Scenario: Ledger and front matter disagree

- **WHEN** a document's front-matter status does not match the latest ledger entry for that path
- **THEN** validation SHALL report a reconciliation error naming both values
- **AND** the system SHALL NOT silently prefer either source

### Requirement: Canon Fact Provenance

Facts recorded in `canon/locks.yaml`, `canon/characters.md`, and `canon/timeline.md` SHALL carry provenance identifying the accepted document that established them. A canon fact whose provenance points at a document that is not in `accepted` state SHALL be reported as unsupported.

#### Scenario: Lock cites an accepted source

- **WHEN** a canon lock records that a character's age is 34
- **AND** its provenance names chapter 2, which is in `accepted` state
- **THEN** validation SHALL treat the lock as supported

#### Scenario: Lock cites a superseded source

- **WHEN** a canon lock's provenance names a document now in `superseded` state
- **THEN** validation SHALL report the lock as unsupported
- **AND** the report SHALL name the superseding document so the author can re-derive the fact

#### Scenario: Lock has no provenance

- **WHEN** a canon lock carries no provenance field
- **THEN** validation SHALL report a warning rather than an error
- **AND** the lock SHALL remain in force

### Requirement: Migration Of Existing Installations

On first upgrade, the system SHALL assign `accepted` state to every manuscript and canon document already present in a series, SHALL write a corresponding ledger entry with actor `migration`, and SHALL NOT alter document content other than inserting the `status` field where absent. Migration SHALL be idempotent.

#### Scenario: Existing manuscripts are migrated

- **WHEN** upgrade runs against a series containing twelve chapters with no `status` field
- **THEN** all twelve SHALL receive `status: accepted`
- **AND** twelve ledger entries with actor `migration` SHALL be appended
- **AND** no other front-matter field SHALL change

#### Scenario: Migration runs twice

- **WHEN** migration is run a second time against an already-migrated series
- **THEN** no document SHALL be modified
- **AND** no new ledger entries SHALL be appended

#### Scenario: Existing status values are preserved

- **WHEN** a chapter already carries `status: draft` from the legacy front-matter convention
- **THEN** migration SHALL map it to `imported` rather than `accepted`
- **AND** the mapping SHALL be reported in the migration summary
