# Manuscript Validation

## ADDED Requirements

### Requirement: The Validator Runs Standalone

The validator SHALL execute without OpenCode, without any MCP server, and without network access. Given identical inputs it SHALL produce identical output, and it SHALL NOT modify any file it reads.

#### Scenario: Validator runs with no agent present

- **WHEN** the validator is invoked on a series directory on a machine where OpenCode is not installed
- **THEN** it SHALL complete and report findings

#### Scenario: Validator runs with no network

- **WHEN** the validator is invoked with no network route available
- **THEN** it SHALL complete without attempting a network call

#### Scenario: Output is reproducible

- **WHEN** the validator is invoked twice on unchanged inputs
- **THEN** both runs SHALL produce byte-identical machine-readable output

#### Scenario: Inputs are not modified

- **WHEN** the validator completes a run
- **THEN** every file it read SHALL be unchanged

### Requirement: A Check Qualifies As An Invariant Only If It Is Decidable

A check SHALL be implemented as an invariant only when its outcome follows from file content, the series manifest, and declared canon, without interpreting meaning, intent, or narrative context. A check whose correctness depends on context SHALL be implemented as a candidate instead.

#### Scenario: Decidable check is an invariant

- **WHEN** a check compares a declared front matter value against a value computed from the file
- **THEN** it SHALL be classified as an invariant
- **AND** its findings SHALL be reported as violations

#### Scenario: Context-dependent check is not an invariant

- **WHEN** a check cannot determine whether a match is a defect without reading surrounding narrative
- **THEN** it SHALL NOT be classified as an invariant

#### Scenario: Classification is explicit

- **WHEN** a rule is defined
- **THEN** its definition SHALL record whether it produces violations or candidates
- **AND** a rule with no recorded classification SHALL cause the validator to fail at startup

### Requirement: File And Front Matter Structure Is Validated

The validator SHALL check that manuscript files follow the declared naming convention, that front matter parses as well-formed YAML, that every required field is present, that fields constrained to a fixed set contain a permitted value, and that the chapter number encoded in the filename matches the chapter number in the front matter.

#### Scenario: Filename does not match the convention

- **WHEN** a manuscript file's name does not match the declared chapter naming pattern
- **THEN** the validator SHALL report a violation identifying the expected pattern

#### Scenario: Front matter is malformed

- **WHEN** a file's front matter is not well-formed YAML
- **THEN** the validator SHALL report a violation with the parse error and its location
- **AND** SHALL NOT report downstream field findings for that file

#### Scenario: Required field is missing

- **WHEN** a required front matter field is absent
- **THEN** the validator SHALL report a violation naming the field

#### Scenario: Enumerated field holds an unpermitted value

- **WHEN** a front matter field constrained to a fixed set holds a value outside that set
- **THEN** the validator SHALL report a violation listing the permitted values

#### Scenario: Filename and front matter disagree

- **WHEN** the chapter number in a filename differs from the chapter number in that file's front matter
- **THEN** the validator SHALL report a violation stating both values

### Requirement: Declared Word Count Matches Content

The validator SHALL compute the word count of a manuscript's body, excluding front matter, and compare it against the declared count. It SHALL report a violation when the two differ by more than a configured tolerance, and the counting method SHALL be documented and stable.

#### Scenario: Declared count is within tolerance

- **WHEN** the declared word count differs from the computed count by less than the tolerance
- **THEN** no finding SHALL be reported

#### Scenario: Declared count is stale

- **WHEN** the declared word count differs from the computed count by more than the tolerance
- **THEN** the validator SHALL report a violation stating the declared value, the computed value, and the tolerance

#### Scenario: Counting method is stable

- **WHEN** the same body text is counted by two runs of the validator
- **THEN** both runs SHALL produce the same count

### Requirement: Chapter Sequencing Is Validated Across A Book

The validator SHALL evaluate a book's manuscript directory as a set, reporting duplicate chapter numbers, gaps in the sequence, and files that claim to belong to a book the manifest does not list.

#### Scenario: Two files claim the same chapter number

- **WHEN** two manuscript files in a book declare the same chapter number
- **THEN** the validator SHALL report a violation naming both paths

#### Scenario: Sequence has a gap

- **WHEN** a book's chapter numbers skip a value within the drafted range
- **THEN** the validator SHALL report a finding identifying the missing number

#### Scenario: File claims an unknown book

- **WHEN** a manuscript file's front matter names a book absent from the series manifest
- **THEN** the validator SHALL report a violation

#### Scenario: Special chapters are handled

- **WHEN** a book contains chapters outside the ordinary numeric range as defined by the framework's conventions
- **THEN** the validator SHALL apply the documented convention
- **AND** SHALL NOT report those chapters as sequence defects

### Requirement: Series Manifest Integrity Is Validated

The validator SHALL check that the series manifest parses, that every path it references exists, that every book directory it declares is present, and that no manuscript directory exists outside the manifest's declared structure.

#### Scenario: Manifest references a missing path

- **WHEN** the manifest names a canon, lore, outline, or manuscript path that does not exist
- **THEN** the validator SHALL report a violation naming the path and the manifest key

#### Scenario: Directory exists outside the manifest

- **WHEN** a manuscript directory exists that the manifest does not declare
- **THEN** the validator SHALL report a finding identifying the undeclared directory

#### Scenario: Manifest is malformed

- **WHEN** the series manifest is not well-formed
- **THEN** the validator SHALL report a violation and SHALL NOT proceed to series-scoped checks

### Requirement: Canon Terms Are Matched Exactly

Where canon declares an exact spelling for a name, title, designation, or other locked term, the validator SHALL report occurrences in manuscript text that differ from the declared spelling by case or by a declared variant form. It SHALL NOT attempt to judge whether the occurrence is a legitimate in-world variation.

#### Scenario: Locked term is misspelled

- **WHEN** manuscript text contains a term matching a declared canon term under case-insensitive comparison but differing from its declared spelling
- **THEN** the validator SHALL report a finding quoting both forms and their locations

#### Scenario: Declared variants are permitted

- **WHEN** canon declares permitted variant forms for a term
- **THEN** an occurrence matching a declared variant SHALL NOT be reported

#### Scenario: Judgement is not attempted

- **WHEN** a term differs from its canon spelling
- **THEN** the finding SHALL state the discrepancy
- **AND** SHALL NOT assert whether the difference is an error or an intentional in-world variation

### Requirement: Findings Have Stable Identifiers

Every finding SHALL carry an identifier derived from its rule, its file, and the content it matched, such that the identifier is unchanged by edits elsewhere in the same file and differs between distinct occurrences of the same rule in the same file.

#### Scenario: Identifier survives an unrelated edit

- **WHEN** a file is edited in a region unrelated to a finding and the validator is re-run
- **THEN** that finding SHALL carry the same identifier as before

#### Scenario: Distinct occurrences differ

- **WHEN** one rule matches twice in the same file
- **THEN** the two findings SHALL carry different identifiers

#### Scenario: Resolved finding disappears

- **WHEN** the content that produced a finding is corrected
- **THEN** that identifier SHALL be absent from the next run's output

### Requirement: Findings Can Be Suppressed And Baselined

The validator SHALL support suppressing an individual finding by identifier with a recorded reason, and SHALL support comparing a run against a recorded baseline to report only findings not present in it. A suppression SHALL NOT silence a different finding, and an obsolete suppression SHALL be reported.

#### Scenario: Suppressed finding is withheld

- **WHEN** a finding's identifier appears in the suppression list
- **THEN** that finding SHALL be excluded from the reported results
- **AND** SHALL be counted in a suppressed total

#### Scenario: Suppression requires a reason

- **WHEN** a suppression entry carries no reason
- **THEN** the validator SHALL report it as invalid

#### Scenario: Obsolete suppression is surfaced

- **WHEN** a suppression's identifier matches no finding in the current run
- **THEN** the validator SHALL report the suppression as obsolete

#### Scenario: Baseline comparison reports only new findings

- **WHEN** the validator runs against a recorded baseline
- **THEN** it SHALL report findings absent from the baseline
- **AND** SHALL report the count of baselined findings it withheld

### Requirement: Output Is Both Machine-Readable And Human-Readable

The validator SHALL emit a structured machine-readable report containing, for every finding, its identifier, rule, kind, severity, path, location range, matched text, and the canon or rule source that justifies it. It SHALL separately emit a human-readable report for the author. Both SHALL be produced from the same finding set.

#### Scenario: Machine-readable report is complete

- **WHEN** the validator emits structured output
- **THEN** every finding SHALL include identifier, rule, kind, severity, path, location range, matched text, and justifying source

#### Scenario: Reports agree

- **WHEN** both report forms are produced from one run
- **THEN** they SHALL describe the same findings with the same severities

#### Scenario: Structured output is schema-valid

- **WHEN** structured output is produced
- **THEN** it SHALL validate against the published output schema

### Requirement: Exit Status Reflects Outcome

The validator SHALL exit with distinct, documented statuses for a clean run, a run reporting candidates or advisory findings only, a run reporting invariant violations, and a run that failed to execute. A failure to execute SHALL NOT be reported as a clean run.

#### Scenario: Clean run

- **WHEN** no findings are produced
- **THEN** the validator SHALL exit with the success status

#### Scenario: Invariant violation present

- **WHEN** at least one invariant violation is reported
- **THEN** the validator SHALL exit with the violation status

#### Scenario: Execution failed

- **WHEN** the validator cannot complete, such as on an unreadable input or an internal error
- **THEN** it SHALL exit with the error status
- **AND** SHALL NOT emit a report implying the inputs were clean

### Requirement: The Validator Is Verified Against A Golden Corpus

The repository SHALL contain a synthetic series whose defects are catalogued, and the validator's output against that corpus SHALL be asserted exactly. The corpus SHALL include files that are correct, so that a rule firing on correct input fails the suite.

#### Scenario: Known defects are detected

- **WHEN** the validator runs against the golden corpus
- **THEN** its output SHALL match the catalogued expected findings exactly

#### Scenario: Correct files produce no findings

- **WHEN** the validator runs against the corpus files catalogued as correct
- **THEN** it SHALL report no findings for them

#### Scenario: Rule change without corpus update fails

- **WHEN** a rule's behaviour changes and the expected output is not updated
- **THEN** the test suite SHALL fail

#### Scenario: Corpus is reused by install verification

- **WHEN** installation verification needs a fixture containing known defects
- **THEN** it SHALL use this corpus rather than a separate one

### Requirement: Rule Definitions Are The Single Source Of Truth

Every rule SHALL be defined once, in the validator, carrying its identifier, kind, severity, description, and the editorial standard it derives from. Documentation describing the rules SHALL be generated from those definitions or checked against them, and a divergence SHALL fail a check.

#### Scenario: Documentation diverges from definitions

- **WHEN** skill or repository documentation describes a rule that no definition matches
- **THEN** a check SHALL fail identifying the divergence

#### Scenario: Rule is added

- **WHEN** a new rule definition is added
- **THEN** its documentation SHALL be produced from that definition without separate authoring

#### Scenario: Definition cites its source

- **WHEN** a rule is defined
- **THEN** it SHALL record the editorial standard it enforces

### Requirement: Validation Runs At The Promotion Gate

Promotion of an artefact into the canon region SHALL run the validator against the staged artefact and SHALL refuse promotion when an invariant violation is reported. The refusal SHALL NOT be bypassable by the agent proposing the promotion.

#### Scenario: Staged artefact violates an invariant

- **WHEN** promotion is attempted for an artefact with an invariant violation
- **THEN** the promotion SHALL be refused
- **AND** the violation SHALL be reported to the author

#### Scenario: Candidates do not block promotion

- **WHEN** a staged artefact produces candidates but no invariant violation
- **THEN** promotion SHALL be permitted
- **AND** the candidates SHALL be reported

#### Scenario: Agent cannot bypass the gate

- **WHEN** the agent requests promotion with validation disabled or skipped
- **THEN** the request SHALL be refused
