# MCP Provisioning

## ADDED Requirements

### Requirement: Only Used Components Are Provisioned

Setup SHALL NOT install a component that no documented workflow uses, SHALL NOT prompt for credentials to such a component, and SHALL NOT include it in the generated configuration. A component's presence in the installer SHALL be justified by at least one skill or documented workflow that calls it.

#### Scenario: Unused component is absent from a new install

- **WHEN** a clean installation completes
- **THEN** no component lacking a documented caller SHALL be installed
- **AND** no credential SHALL have been requested for such a component
- **AND** no configuration entry SHALL reference it

#### Scenario: Unused component is removed on upgrade

- **WHEN** an existing installation containing an unused component is upgraded
- **THEN** the component's binary, configuration entry, and stored credential SHALL be removed
- **AND** the removal SHALL be reported to the user

#### Scenario: A component gains no caller

- **WHEN** a provisioned component is referenced by no skill and no documented workflow
- **THEN** a check SHALL fail identifying the orphaned component

### Requirement: Optional Components Are Opt-In

Components that are not required for the core review workflow SHALL be declined by default. Setup SHALL present each optional component with what it provides, what it costs, and any documented limitation, and SHALL install it only on explicit acceptance.

#### Scenario: User is offered an optional component

- **WHEN** setup reaches an optional component
- **THEN** it SHALL state what the component provides and what it requires
- **AND** the default response SHALL be to decline

#### Scenario: User declines

- **WHEN** the user declines an optional component
- **THEN** no part of that component SHALL be installed
- **AND** no credential for it SHALL be requested
- **AND** the installation SHALL complete successfully without it

#### Scenario: Non-interactive install

- **WHEN** setup runs without an interactive prompt available
- **THEN** optional components SHALL be treated as declined unless explicitly selected by flag

#### Scenario: Core workflow is unaffected

- **WHEN** every optional component is declined
- **THEN** manuscript intake, validation, and review SHALL function

### Requirement: Experimental Components Are Labelled

A component whose upstream documents it as experimental, or as lacking authentication, authorization, or input-trust protections, SHALL be presented as experimental at the point of choice, with those limitations stated in the prompt rather than only in documentation.

#### Scenario: Limitations are stated before installation

- **WHEN** setup offers a component whose upstream documents missing security controls
- **THEN** the prompt SHALL state which controls are missing
- **AND** SHALL state the consequence for a user who accepts

#### Scenario: Documentation matches the prompt

- **WHEN** documentation describes an experimental component
- **THEN** it SHALL carry the same limitations stated in the install prompt

### Requirement: Provisioned Data Services Bind To Loopback

A data service provisioned by setup for local use SHALL accept connections only from the local machine. Its container or process SHALL publish its port on the loopback interface, and its image or package SHALL be pinned to an exact version.

#### Scenario: Service is reachable locally

- **WHEN** a provisioned data service is started
- **THEN** it SHALL accept connections from the local machine

#### Scenario: Service is not reachable remotely

- **WHEN** a connection to the provisioned data service is attempted from another host on the network
- **THEN** the connection SHALL be refused

#### Scenario: Existing installation is rebound

- **WHEN** an upgrade finds a provisioned data service published on all interfaces
- **THEN** the upgrade SHALL rebind it to loopback
- **AND** SHALL report the change and its effect on any remote access

#### Scenario: Image is pinned

- **WHEN** setup starts a provisioned data service container
- **THEN** the image reference SHALL specify an exact version
- **AND** SHALL NOT be a floating tag

### Requirement: Configuration Reflects Actual Enablement

The generated configuration SHALL mark a component enabled only when that component was installed, its prerequisites are satisfied, and any credential it requires is present. A declined, failed, or uncredentialed component SHALL be marked disabled or omitted.

#### Scenario: Credential was not provided

- **WHEN** a component requiring a credential is installed but no credential was supplied
- **THEN** the configuration SHALL NOT mark that component enabled

#### Scenario: Component failed verification

- **WHEN** a component fails its post-install health check
- **THEN** the configuration SHALL NOT mark it enabled

#### Scenario: Component was declined

- **WHEN** the user declined an optional component
- **THEN** the configuration SHALL contain no enabled entry for it

#### Scenario: Component is fully provisioned

- **WHEN** a component is installed, credentialed, and verified
- **THEN** the configuration SHALL mark it enabled

### Requirement: Skills Degrade When Their Server Is Absent

Every skill whose function depends on an MCP server SHALL define its behaviour when that server is unavailable. The defined behaviour SHALL be to continue with reduced capability and report the limitation, not to fail, not to retry indefinitely, and not to invent results the absent server would have supplied.

#### Scenario: Dependent skill runs without its server

- **WHEN** a skill that depends on an MCP server is loaded and that server is not configured
- **THEN** the skill SHALL perform the portion of its function that does not require the server
- **AND** SHALL report which capability is unavailable and why

#### Scenario: Server is configured but unreachable

- **WHEN** a dependent skill calls a configured server that does not respond
- **THEN** the skill SHALL report the failure
- **AND** SHALL NOT present absent data as an absence of findings

#### Scenario: Results are never fabricated

- **WHEN** a skill cannot reach the server that would supply a reference, pattern, or stored fact
- **THEN** the skill SHALL state that the lookup could not be performed
- **AND** SHALL NOT supply a value from its own knowledge as though it came from the server

#### Scenario: Degradation is documented

- **WHEN** a skill depends on an optional server
- **THEN** the skill file SHALL state the degraded behaviour explicitly

### Requirement: Memory Scoping Is Correct In Every Example

Where a component requires an explicit scope parameter to address the correct partition, every documented example SHALL supply that parameter. A documented example SHALL NOT demonstrate a call that relies on a fallback scope the surrounding documentation warns against.

#### Scenario: Read example supplies scope

- **WHEN** documentation shows a query against a scoped store
- **THEN** the example SHALL include the explicit scope parameter

#### Scenario: Write example supplies scope

- **WHEN** documentation shows a write to a scoped store
- **THEN** the example SHALL include the explicit scope parameter

#### Scenario: Scope naming constraint is applied

- **WHEN** a scope identifier is derived from a directory or series name containing characters the store cannot index
- **THEN** the documented derivation SHALL produce an identifier the store can index
- **AND** every example SHALL use an identifier produced by that derivation

#### Scenario: Example is checked

- **WHEN** skill documentation is validated
- **THEN** a check SHALL fail on any example call to a scoped store that omits the scope parameter

### Requirement: Store Writes Have Defined Failure Handling

An operation that writes to an external store SHALL define a timeout, a bounded retry policy, and the behaviour on exhaustion. Unverified success SHALL NOT be reported, and a failed write SHALL NOT block the editorial work that produced it.

#### Scenario: Write succeeds within timeout

- **WHEN** a store write completes and is confirmed within its timeout
- **THEN** the operation SHALL report success

#### Scenario: Write is not confirmed

- **WHEN** a store write is not confirmed within its timeout after the permitted retries
- **THEN** the operation SHALL report the write as unconfirmed
- **AND** SHALL NOT report it as stored

#### Scenario: Editorial work continues

- **WHEN** a store write fails
- **THEN** the review or finding that produced it SHALL still be delivered to the author
- **AND** the delivered result SHALL note that it was not persisted

### Requirement: Service Recovery Does Not Assume Fixed Names

Instructions for recovering a provisioned service SHALL locate that service by a property the framework controls, such as a label applied at creation, rather than by assuming a specific container or process name.

#### Scenario: Service is located by a controlled property

- **WHEN** a recovery instruction needs to find a provisioned service
- **THEN** it SHALL query by a label or identifier the framework applied at provisioning time

#### Scenario: Service is not found

- **WHEN** the provisioned service cannot be located
- **THEN** the instruction SHALL report that it is not provisioned
- **AND** SHALL NOT attempt to start an unrelated service that happens to share a name
