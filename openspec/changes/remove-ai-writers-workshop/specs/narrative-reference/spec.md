## ADDED Requirements

### Requirement: Narrative Reference Is Framework-Owned And Local
Novel Forge SHALL ship its narrative-pattern reference as a document under `templates/`, deploy it with the editorial payload, and version it with the framework. The reference SHALL be usable without Python, an MCP process, dependency installation, network access, or third-party runtime data.

#### Scenario: Fresh installation is offline
- **WHEN** Novel Forge is installed with no network access beyond the framework source already present
- **THEN** the installed editorial payload SHALL include the narrative-pattern reference
- **AND** the reference SHALL require no external server or package installation

#### Scenario: Framework is upgraded
- **WHEN** an upgrade deploys a newer framework-owned narrative reference
- **THEN** deployment SHALL apply the existing manifest and backup policy for editable payload files
- **AND** SHALL report any author-edited version preserved before replacement

### Requirement: Narrative Workshop Reads The Local Reference Directly
The `narrative-workshop` skill SHALL direct the agent to read the deployed narrative reference document for structural pattern analysis. Every reference path and section name in the skill SHALL resolve to content present in the deployed document. The skill SHALL NOT call AI Writers Workshop tools, SHALL NOT require an MCP configuration entry, and SHALL NOT retain a degraded-server behavior for the removed component.

#### Scenario: Skill performs structural analysis
- **WHEN** a review requires a narrative-pattern stage or structural vocabulary covered by the shipped reference
- **THEN** the skill SHALL read the framework-owned reference directly
- **AND** SHALL base its analysis on that document and the author's manuscript, outline, and canon files

#### Scenario: No MCP server is configured
- **WHEN** the `narrative-workshop` skill is loaded on an installation with no AI Writers Workshop server
- **THEN** the supported local reference workflow SHALL remain fully available
- **AND** the skill SHALL NOT report degraded behavior caused by the absent server

#### Scenario: Skill references are checked
- **WHEN** repository tests inspect every local-reference path and section cited by `narrative-workshop`
- **THEN** each cited path SHALL identify the deployed narrative reference
- **AND** each cited section SHALL exist in that document

### Requirement: Reference Scope Respects The Product Boundary
The shipped reference and `narrative-workshop` instructions SHALL support structural editorial analysis and SHALL NOT instruct the agent to generate prose, scenes, outlines, characters, projects, or compiled narratives. They SHALL preserve the rule that author intent and accepted project sources outrank generic narrative patterns.

#### Scenario: Structural pattern is consulted
- **WHEN** a reviewer compares a chapter or outline with a shipped narrative pattern
- **THEN** the result SHALL be presented as editorial reference rather than a prescriptive creative decision
- **AND** the author's accepted sources SHALL remain authoritative

#### Scenario: Prose generation is requested through the skill
- **WHEN** a request would use the narrative reference to generate story prose or replace an author-owned outline
- **THEN** the skill SHALL decline that operation as outside Novel Forge's continuity role

### Requirement: Reference Content Replaces The Useful Upstream Data Deliberately
The framework-owned document SHALL retain only the structural stages and review vocabulary for the Hero's Journey and transformation pattern selected from the pinned upstream reference data. Archetype lookup, plotline lookup, and dynamic MCP analysis SHALL be removed rather than represented as locally supported capabilities. The document SHALL identify its framework-local authority and SHALL NOT include upstream test-run stories, server implementation, floating dependency instructions, or system-prompt essays merely because they existed in the cloned repository.

#### Scenario: Reference payload is reviewed
- **WHEN** the shipped narrative reference is compared with the material selected for retention
- **THEN** it SHALL contain the retained structural reference needed by the skill
- **AND** SHALL exclude upstream output artefacts and runtime implementation material

#### Scenario: Skill documentation is reviewed
- **WHEN** repository checks inspect the narrative-workshop documentation
- **THEN** no AI Writers Workshop tool call, server-absence fallback, clone instruction, or network dependency SHALL remain

#### Scenario: Removed reference capabilities are requested
- **WHEN** a user requests an archetype lookup, plotline lookup, or dynamic MCP analysis previously promised by the server-backed skill
- **THEN** the rewritten skill SHALL NOT claim that the local reference provides that capability
- **AND** SHALL limit its supported reference workflow to the Hero's Journey and transformation-pattern content actually shipped

### Requirement: Adapted Reference Preserves Upstream Licence And Provenance
Before any upstream material is copied or adapted, Novel Forge MUST capture the upstream repository identity, pinned commit, copyright notice, and complete MIT licence text. The shipped `templates/references/narrative-patterns.md` document SHALL contain that information in an `Attribution and License` appendix so the notice remains with every deployed copy of the adapted material.

#### Scenario: Upstream material is adapted
- **WHEN** retained narrative-pattern material is copied or adapted into the framework-owned document
- **THEN** its `Attribution and License` appendix SHALL already contain the upstream provenance and copyright notice
- **AND** SHALL reproduce the complete upstream MIT licence text

#### Scenario: Reference is deployed
- **WHEN** `templates/references/narrative-patterns.md` is installed into an author's repository
- **THEN** the deployed document SHALL carry the same attribution, copyright notice, provenance, and complete licence text
