# Manuscript Intake

## MODIFIED Requirements

### Requirement: Atomic publication of extracted jobs

Extraction SHALL write to a temporary location that the reviewing agent does not observe, and the completed job SHALL become visible only through a single atomic rename. A partially extracted job MUST NOT be presented as ready. The published job SHALL reside in the staging region and its documents SHALL enter the document lifecycle in `imported` state. Intake SHALL NOT create or modify any file in the canon region.

#### Scenario: Partial extraction is never visible as ready

- **WHEN** the intake process is terminated during extraction
- **THEN** no job directory appears in the ready state
- **AND** the incomplete temporary directory is identifiable as incomplete on the next run

#### Scenario: Completed job appears in one step

- **WHEN** extraction and validation both succeed
- **THEN** the job becomes visible in the ready state via a single rename operation

#### Scenario: Published job enters as imported

- **WHEN** a job becomes ready
- **THEN** every document it contains SHALL be recorded in `imported` state
- **AND** a lifecycle ledger entry SHALL be appended for each document

#### Scenario: Intake does not write to the canon region

- **WHEN** intake completes for a series that already exists in the repository
- **THEN** no file under that series' `canon/`, `lore/`, `manuscript/`, or `outline/` directories SHALL be created or modified
- **AND** the extracted documents SHALL remain under the staging region until promoted
