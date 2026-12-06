# Tasks — Trim MCP Provisioning

## 1. Component Inventory

- [x] 1.1 Enumerate every component `setup.sh` provisions: binary or clone, credential prompt, configuration entry, documentation mention, and service or container.
- [x] 1.2 For each component, record the skills and documented workflows that call it, with file and line references.
- [x] 1.3 Classify each component as required, optional, or orphaned based on that evidence.
- [x] 1.4 Record the classification in a single declarative source the installer and the orphan check both read, so the two cannot disagree.

## 2. Remove Mem0

- [x] 2.1 Remove the `uv tool install mem0-mcp` installation step from `install_mcp_servers()` in `setup.sh`.
- [x] 2.2 Remove the `MEM0_API_KEY` prompt from `configure_api_keys()` and the variable from `generate_env_file()`.
- [x] 2.3 Remove the `mem0` server block from the generated `opencode.json` and from the reference `opencode.json` in the repository root.
- [x] 2.4 Remove `NF_MEM0_BIN` and any related path resolution from `lib/platform.sh`.
- [x] 2.5 Remove every Mem0 mention from `README.md`, including the API key table and any feature description.
- [x] 2.6 Add an upgrade step that detects an installed Mem0 binary, configuration entry, or stored credential and removes all three.
- [x] 2.7 Make the upgrade report state that the component was removed because nothing in the framework called it.

## 3. Orphan Detection

- [x] 3.1 Write a check that reads the component inventory and greps the skills and documentation for a caller of each provisioned component.
- [x] 3.2 Make the check exit non-zero naming any component with no caller.
- [x] 3.3 Add a fixture that introduces a caller-less component and assert the check fails on it.
- [x] 3.4 Wire the check into CI.

## 4. Bind And Pin The Data Service

- [x] 4.1 Change the FalkorDB `docker run` in `install_docker_falkordb()` to publish on `127.0.0.1:6379:6379`.
- [x] 4.2 Replace the `falkordb/falkordb:latest` image reference with an exact pinned version resolved from the dependency pin file introduced by `harden-installer`.
- [x] 4.3 Apply a framework-owned label to the container at creation time.
- [x] 4.4 Add an upgrade step that detects a container published on all interfaces, recreates it bound to loopback, and preserves its data volume.
- [x] 4.5 Make the upgrade report state that remote access to the store is no longer possible and why.
- [x] 4.6 Add a test asserting the running container's port binding is loopback-only.
- [x] 4.7 Add a test asserting the image reference carries no floating tag.

## 5. Make Optional Components Opt-In

- [x] 5.1 Add an optional-component prompt helper that states what the component provides, what it requires, and any documented limitation, and defaults to decline.
- [x] 5.2 Convert the Graphiti clone, dependency install, and container provisioning behind that prompt.
- [x] 5.3 Write the Graphiti prompt text to state that its MCP server is upstream-documented as an experimental reference implementation with no authentication, no authorization, and no prompt-injection protection, and that it will hold content imported from outside sources.
- [x] 5.4 Convert the AI Writers Workshop clone and configuration behind that prompt.
- [x] 5.5 Write the AI Writers Workshop prompt text to state that it is a first-party component whose public maintenance status is not established.
- [x] 5.6 Add explicit selection flags so non-interactive installs can opt in deliberately.
- [x] 5.7 Make a non-interactive install with no flags decline every optional component.
- [x] 5.8 Make an existing installation keep components it already has rather than re-prompting on upgrade.
- [x] 5.9 Update `README.md` so the documented limitations match the prompt text word for word in substance.

## 6. Honest Enablement Flags

- [ ] 6.1 Build the generated `opencode.json` from the resolved installation state rather than from a static template. — skipped by request; honest enablement depends on health-check work owned by another agent
- [ ] 6.2 Mark a server enabled only when it was installed, its credential is present, and its health check from `harden-installer` passed. — skipped by request; honest enablement depends on health-check work owned by another agent
- [ ] 6.3 Omit declined components from the configuration entirely rather than writing a disabled entry. — skipped by request; group 6 is reserved for the later health-check integration
- [ ] 6.4 Write a disabled entry with a stated reason for a component that was accepted but failed verification. — skipped by request; honest enablement depends on health-check work owned by another agent
- [ ] 6.5 Add tests covering each case: declined, accepted-but-uncredentialed, accepted-but-failed-verification, and fully provisioned. — skipped by request; these cases require the deferred group 6 implementation

## 7. Skill Degradation

- [x] 7.1 Add a degraded-behaviour section to `.opencode/skills/story-memory/SKILL.md` stating what the skill does when the memory server is absent or unreachable.
- [x] 7.2 State in that section that an unavailable store means recall could not be performed, which is not the same as no prior knowledge existing.
- [x] 7.3 Add a degraded-behaviour section to `.opencode/skills/narrative-workshop/SKILL.md` stating what it does when the reference server is absent.
- [x] 7.4 State in that section that the skill must not supply a pattern, archetype, or plotline definition from its own knowledge when the lookup fails.
- [x] 7.5 Add the same anti-fabrication clause to any other skill that calls an optional server.
- [x] 7.6 Remove the unconditional "query the knowledge graph before reading any file" instruction and replace it with a conditional that resolves to the degraded path when the store is not configured.
- [x] 7.7 Reconcile `AGENTS.md`'s session protocol with the degraded path so a session with no memory store is a documented normal case rather than a failure.

## 8. Scoping Correctness

- [x] 8.1 Fix the `search_nodes` example in `.opencode/skills/story-memory/SKILL.md` to pass the explicit scope parameter.
- [x] 8.2 Audit every other read and write example in that skill and in `AGENTS.md` and add the scope parameter wherever it is missing.
- [x] 8.3 State the scope derivation rule once, including the character substitution the store's index requires, and reference it from the examples rather than restating it.
- [x] 8.4 Make every example use an identifier the stated derivation would actually produce.
- [x] 8.5 Write a check that fails on any documented call to the scoped store that omits the scope parameter.
- [x] 8.6 Add a fixture containing a scope-less example and assert the check fails on it.
- [x] 8.7 Wire the check into CI.

## 9. Store Write Failure Handling

- [x] 9.1 Define a timeout for store writes in the skill instructions.
- [x] 9.2 Define a bounded retry count and the interval between attempts.
- [x] 9.3 Define the exhaustion behaviour: report the write as unconfirmed, never as stored.
- [x] 9.4 State that the editorial finding or decision that produced the write is still delivered to the author, annotated as not persisted.
- [x] 9.5 Replace the current unbounded "verify the write afterwards" instruction with the bounded policy.

## 10. Label-Based Service Recovery

- [x] 10.1 Replace the `docker ps --filter name=falkordb` recovery instruction in `AGENTS.md` and `.opencode/skills/story-memory/SKILL.md` with a label filter.
- [x] 10.2 State that a service not matching the label is not framework-provisioned and must not be started.
- [x] 10.3 Define the report when no matching service is found: the store is not provisioned, with the opt-in step that would provision it.
- [x] 10.4 Add a test that a same-named container without the framework label is not treated as the provisioned service.

## 11. Verification

- [ ] 11.1 Run a clean install declining every optional component and confirm intake, validation, and review all function. — skipped by request; group 11 runs after deferred honest-enablement and health-check work
- [ ] 11.2 Run a clean install accepting every optional component and confirm each is enabled in the configuration and passes its health check. — skipped by request; group 11 runs after deferred honest-enablement and health-check work
- [ ] 11.3 Run a non-interactive install with no flags and confirm every optional component is declined. — skipped by request; group 11 is reserved for the final integrated verification pass
- [ ] 11.4 Upgrade a pre-change installation and confirm Mem0 is removed, the data service is rebound to loopback, and both are reported. — skipped by request; group 11 is reserved for the final integrated verification pass
- [ ] 11.5 Attempt a connection to the data service from another host and confirm it is refused. — skipped by request; group 11 is reserved for the final integrated verification pass
- [ ] 11.6 Load each dependent skill with its server absent and confirm it reports the limitation rather than fabricating a result. — skipped by request; group 11 is reserved for the final integrated verification pass
- [ ] 11.7 Run the orphan check and the scoping check and confirm both pass on the repository and fail on their fixtures. — skipped by request; group 11 is reserved for the final integrated verification pass
- [ ] 11.8 Confirm `README.md` states the same limitations the install prompts state. — skipped by request; group 11 is reserved for the final integrated verification pass
