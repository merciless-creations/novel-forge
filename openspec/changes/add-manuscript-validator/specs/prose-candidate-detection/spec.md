# Prose Candidate Detection

## ADDED Requirements

### Requirement: Candidates Are Reported As Candidates

A prose-rule match SHALL be reported as a candidate for adjudication, not as a violation. Candidate output SHALL state what matched and where, and SHALL NOT assert that the matched text is a defect. Candidates SHALL NOT fail a build, block a promotion, or be counted in a violation total.

#### Scenario: Match is reported without a verdict

- **WHEN** a prose rule matches text
- **THEN** the finding SHALL state the rule, the matched text, and its location
- **AND** SHALL NOT state that the text violates the rule

#### Scenario: Candidates do not fail a run

- **WHEN** a run produces candidates and no invariant violations
- **THEN** the run SHALL NOT exit with the violation status

#### Scenario: Totals are separated

- **WHEN** a report summarises findings
- **THEN** candidate counts SHALL be presented separately from violation counts

### Requirement: Every Candidate Rule States A Bounded Claim

Each candidate rule SHALL carry a written statement of exactly what its detection can and cannot establish. The statement SHALL name the conditions under which the rule produces matches that are not defects, and SHALL be surfaced with the rule's findings.

#### Scenario: Claim accompanies the rule

- **WHEN** a candidate rule is defined
- **THEN** it SHALL carry a statement of what the match does and does not establish

#### Scenario: Claim reaches the adjudicator

- **WHEN** candidates are passed to the model for adjudication
- **THEN** each rule's bounded claim SHALL be available alongside its matches

#### Scenario: Unbounded rule is rejected

- **WHEN** a candidate rule is defined without a bounded claim
- **THEN** the validator SHALL fail at startup identifying the rule

### Requirement: Detection Patterns Match Their Stated Claim

A rule's implementation SHALL detect what its claim says it detects. A pattern that cannot match the rule's own documented examples SHALL fail a check, and a rule's term lists SHALL contain only terms belonging to the category the rule names.

#### Scenario: Pattern matches its documented examples

- **WHEN** a rule publishes example violations
- **THEN** the rule's implementation SHALL match every one of them

#### Scenario: Irregular participles are detected

- **WHEN** text contains a passive construction formed with an irregular past participle
- **THEN** the passive-construction rule SHALL match it
- **AND** a suffix-only pattern SHALL NOT be the sole detection mechanism

#### Scenario: Term list contains only category members

- **WHEN** a rule names a category of terms
- **THEN** its list SHALL contain only terms belonging to that category
- **AND** a term outside the category SHALL fail a check

#### Scenario: Neutral constructions are not listed as worn phrases

- **WHEN** a phrase is proposed for the worn-phrase list
- **THEN** it SHALL be accepted only if it is worn as a complete phrase
- **AND** a phrase that is a neutral grammatical fragment SHALL NOT be listed

#### Scenario: Known exclusions are documented and applied

- **WHEN** a rule's pattern matches a form that is reliably not a member of the target category
- **THEN** the rule SHALL carry a documented exclusion list
- **AND** the excluded forms SHALL NOT produce candidates

### Requirement: Dialogue Is Distinguished From Narration

Rules that apply only to narration SHALL NOT produce candidates from dialogue, and rules that apply only to dialogue SHALL NOT produce candidates from narration. Where a rule's scope cannot be determined for a passage, the candidate SHALL record that its scope is uncertain.

#### Scenario: Narration-scoped rule skips dialogue

- **WHEN** a narration-scoped rule's pattern appears inside quoted dialogue
- **THEN** no candidate SHALL be produced

#### Scenario: Dialogue-scoped rule skips narration

- **WHEN** a dialogue-scoped rule's pattern appears in narration
- **THEN** no candidate SHALL be produced

#### Scenario: Scope is uncertain

- **WHEN** a passage's dialogue boundaries cannot be determined reliably
- **THEN** any candidate produced from it SHALL record that its scope is uncertain

### Requirement: Character Names Are Resolved From Canon

Rules that depend on knowing the series' character names SHALL obtain them from the series' canon files, including aliases and titles where declared. Such a rule SHALL NOT infer names from the manuscript text, and SHALL report reduced coverage when canon names are unavailable.

#### Scenario: Names are read from canon

- **WHEN** a name-dependent rule runs on a series with a canon character file
- **THEN** it SHALL use the names, aliases, and titles declared there

#### Scenario: Canon names are unavailable

- **WHEN** a name-dependent rule runs on a series with no readable canon character file
- **THEN** the rule SHALL report that its coverage is reduced
- **AND** SHALL NOT infer character names from the manuscript

### Requirement: Soft Guidelines Are Reported As Metrics

An editorial standard expressed as a preference rather than a prohibition SHALL be reported as a measurement with its stated target, not as a finding against individual passages. The report SHALL make the distinction between a measurement and a finding explicit.

#### Scenario: Length guidance is measured

- **WHEN** a standard expresses a preferred range rather than a limit
- **THEN** the validator SHALL report the measured distribution against that range

#### Scenario: Preference is not reported as a defect

- **WHEN** a passage falls outside a preferred range
- **THEN** it SHALL NOT be reported as a violation

#### Scenario: Outliers are surfaced

- **WHEN** the measured distribution contains passages far outside the stated range
- **THEN** the report SHALL identify them as outliers with their locations

### Requirement: Candidate Accuracy Is Measured

Each candidate rule SHALL have a measured precision against an adjudicated sample drawn from real manuscript text, where each match is labelled by a human or by a recorded adjudication as a genuine defect or not. The measurement SHALL be stored with the rule and refreshed when the rule changes.

#### Scenario: Rule carries a measurement

- **WHEN** a candidate rule is included in a profile
- **THEN** it SHALL carry a precision measurement and the sample size it was measured on

#### Scenario: Measurement is refreshed on change

- **WHEN** a rule's pattern, term list, or exclusions change
- **THEN** its stored measurement SHALL be marked stale
- **AND** a check SHALL fail until it is re-measured

#### Scenario: Measurement is reported

- **WHEN** a rule produces candidates
- **THEN** its measured precision SHALL be available with the output

### Requirement: Rules Failing Their Threshold Are Excluded From The Default Profile

A candidate rule whose measured precision falls below its configured threshold SHALL be excluded from the default profile. It MAY remain available in an explicitly selected profile, and its exclusion and the reason SHALL be recorded.

#### Scenario: Rule falls below threshold

- **WHEN** a rule's measured precision is below its threshold
- **THEN** it SHALL NOT run in the default profile

#### Scenario: Excluded rule is still available

- **WHEN** a user selects a profile that includes excluded rules
- **THEN** those rules SHALL run
- **AND** their output SHALL state that they are below threshold

#### Scenario: Exclusion is visible

- **WHEN** a run completes under the default profile
- **THEN** the report SHALL list rules excluded for accuracy and the reason

### Requirement: Adjudication Is Performed By The Model, Not The Tool

Skills that consume candidates SHALL adjudicate each one against its surrounding context and report a verdict with reasoning. A skill SHALL NOT restate candidates as violations without adjudication, and SHALL NOT perform its own pattern scanning in place of the validator.

#### Scenario: Skill adjudicates each candidate

- **WHEN** a skill receives candidates for a chapter
- **THEN** it SHALL state for each one whether it is a defect in context and why

#### Scenario: Skill does not rescan

- **WHEN** a skill has validator output available
- **THEN** it SHALL NOT perform its own regex scanning for the same rules

#### Scenario: Unadjudicated candidates are labelled

- **WHEN** a skill reports candidates it did not adjudicate
- **THEN** it SHALL label them as unadjudicated
- **AND** SHALL NOT present them as confirmed defects
