# Framework Deployment

## ADDED Requirements

### Requirement: Every Framework Skill Is Deployed

Deployment SHALL install every skill present in the framework repository. The set of deployed skills SHALL be derived from the repository contents or from a manifest that is verified against the repository contents. Deployment SHALL NOT rely on a list maintained separately from the skills themselves.

#### Scenario: All skills are installed

- **WHEN** deployment runs against a repository containing a set of skills
- **THEN** every one of those skills SHALL be present in the target repository after deployment

#### Scenario: A skill is added to the framework

- **WHEN** a new skill directory is added to the framework repository and deployment runs
- **THEN** the new skill SHALL be deployed without any change to deployment code

#### Scenario: Manifest diverges from repository contents

- **WHEN** a manifest is used and it does not match the set of skills present in the repository
- **THEN** deployment SHALL fail naming the skills that differ
- **AND** SHALL NOT deploy a partial set

#### Scenario: Deployment is verified

- **WHEN** deployment completes
- **THEN** it SHALL verify each expected skill exists at its target path
- **AND** SHALL report any that are missing as a failure

### Requirement: Skills Are Self-Describing

Each skill file SHALL begin with YAML frontmatter declaring at minimum a `name` and a `description`. The `name` SHALL match the skill's directory name. The `description` SHALL state when the skill applies, in terms an agent can match against a task.

#### Scenario: Skill declares its identity

- **WHEN** a skill file is read
- **THEN** its frontmatter SHALL contain `name` and `description`
- **AND** `name` SHALL equal the containing directory's name

#### Scenario: Frontmatter is missing or malformed

- **WHEN** deployment encounters a skill file without parseable frontmatter containing the required fields
- **THEN** deployment SHALL fail naming the skill and the missing or malformed field

#### Scenario: Description states applicability

- **WHEN** a skill's description is written
- **THEN** it SHALL describe the conditions under which the skill should be loaded
- **AND** SHALL NOT consist solely of a restatement of the skill's name

### Requirement: Deployed Files Are Checksummed

Deployment SHALL record a manifest of every file it writes into the target repository, including each file's content checksum and the framework version that produced it. The manifest SHALL be stored in the target repository and SHALL be the basis for detecting later modification.

#### Scenario: Manifest is written

- **WHEN** deployment writes framework files into the target repository
- **THEN** a manifest SHALL record each file's path, content checksum, and originating framework version

#### Scenario: Modification is detected

- **WHEN** deployment runs and a target file's current checksum differs from its recorded checksum
- **THEN** that file SHALL be treated as author-modified

#### Scenario: File is unmodified

- **WHEN** a target file's current checksum matches its recorded checksum
- **THEN** that file SHALL be treated as unmodified and MAY be replaced without backup

#### Scenario: No manifest exists

- **WHEN** deployment runs against a target repository with no manifest, such as an installation predating this requirement
- **THEN** every existing framework file SHALL be treated as potentially author-modified

### Requirement: Author Modifications Are Never Silently Destroyed

Deployment SHALL NOT overwrite an author-modified framework file without preserving the existing content. The preserved copy SHALL remain in the target repository at a path the author can find, and deployment SHALL report both what changed and where the previous version was kept.

#### Scenario: Modified file is replaced

- **WHEN** deployment replaces a file detected as author-modified
- **THEN** the existing content SHALL first be copied to a backup path that does not collide with any previous backup
- **AND** the backup path SHALL be reported to the author

#### Scenario: Multiple upgrades preserve each version

- **WHEN** deployment backs up a file that already has a backup from a previous run
- **THEN** the new backup SHALL NOT overwrite the previous one

#### Scenario: Content is identical

- **WHEN** the file deployment would write is byte-identical to the file already present
- **THEN** no write and no backup SHALL occur
- **AND** the file SHALL NOT be reported as changed

#### Scenario: Author is told what to reconcile

- **WHEN** deployment completes having backed up one or more modified files
- **THEN** the summary SHALL list each affected file and its backup path
- **AND** SHALL state that the author's changes were not carried forward automatically

### Requirement: Generated Configuration Preserves Author Entries

The generated project configuration SHALL be updated rather than replaced when it already exists. Entries the framework owns SHALL be brought up to date; entries the framework does not own SHALL be preserved.

#### Scenario: Existing configuration is updated

- **WHEN** deployment finds an existing project configuration
- **THEN** framework-owned entries SHALL be updated to current values
- **AND** entries not owned by the framework SHALL be left intact

#### Scenario: Configuration cannot be parsed

- **WHEN** the existing configuration cannot be parsed
- **THEN** deployment SHALL back it up, write a fresh configuration, and report that the previous file could not be merged

#### Scenario: Framework ownership is recorded

- **WHEN** the framework writes a configuration entry
- **THEN** the manifest SHALL record which entries the framework owns

### Requirement: Installer Instructions Are Separate From Deployed Instructions

The editorial instruction file destined for the author's repository SHALL NOT reside at the framework repository root where it would be loaded as the operating instructions for the framework repository itself. Deployed payload SHALL live under a templates path. The framework repository root MAY carry its own instruction file describing contributor context.

#### Scenario: Payload is relocated

- **WHEN** the framework repository is inspected
- **THEN** the editorial instruction file SHALL be located under the templates path
- **AND** SHALL NOT be at the repository root

#### Scenario: Agent works on the framework

- **WHEN** an agent operates in the framework repository
- **THEN** the instructions it loads SHALL describe the framework as an installer codebase
- **AND** SHALL NOT instruct it to behave as an editorial continuity agent

#### Scenario: Deployment reads from templates

- **WHEN** deployment copies the editorial instruction file into the target repository
- **THEN** it SHALL read from the templates path
- **AND** the deployed file SHALL appear at the target repository root as before

### Requirement: Deployed Instructions Are Internally Consistent

Deployed instruction files SHALL NOT contain directives that cannot both be satisfied. Where a directive admits exceptions, the exceptions SHALL be stated within the directive rather than contradicting it elsewhere.

#### Scenario: Preservation rule is unambiguous

- **WHEN** an instruction requires pasted prose to be preserved as received
- **THEN** any permitted transformation SHALL be stated as part of that requirement
- **AND** no later instruction SHALL mandate a transformation the requirement forbids

#### Scenario: Contradiction is detected

- **WHEN** a deployed instruction file is found to contain mutually exclusive directives
- **THEN** that SHALL be treated as a defect in the instruction file
- **AND** SHALL be resolved by amending the instructions rather than left to the agent to arbitrate

#### Scenario: Normalisation is separated from preservation

- **WHEN** received content is both preserved and normalised
- **THEN** the preserved copy SHALL be written before normalisation
- **AND** the normalised result SHALL be a distinct artefact from the preserved original

### Requirement: Documentation Matches Deployment

Documentation that enumerates deployed framework files SHALL match what deployment actually installs. A divergence between documentation and deployment SHALL be detectable without reading deployment code.

#### Scenario: Directory listing is accurate

- **WHEN** documentation shows the layout of the deployed repository
- **THEN** the skills listed SHALL be exactly those deployment installs

#### Scenario: Documentation drifts

- **WHEN** a skill is added or removed and documentation is not updated
- **THEN** a check SHALL fail identifying the discrepancy
