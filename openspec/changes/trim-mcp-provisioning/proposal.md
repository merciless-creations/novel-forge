# Trim MCP Provisioning

## Why

Setup installs three MCP servers. Only one is used by the editorial workflow, and all three are installed unconditionally.

Mem0 is the clearest case. `setup.sh:255` installs it, `configure_api_keys()` collects a `MEM0_API_KEY`, and the generated configuration marks it `"enabled": true` even when the user declined to provide a key. It appears nowhere in `AGENTS.md`, nowhere in any of the seven skills, and nowhere in any documented workflow. The framework asks a novelist for credentials to a service it never calls.

AI Writers Workshop could not be verified as a public, maintained package. It is cloned from the same organisation as this framework, unpinned, and the `narrative-workshop` skill that depends on it has no behaviour defined for the case where the server is unavailable — so an installation where that clone fails or that repository disappears produces a skill that instructs the agent to call tools that are not there.

Graphiti carries the sharpest risk. Upstream documents its MCP server as an experimental reference implementation with no authentication, no authorization, and no prompt-injection protection, which makes it unsuitable as a default-on component in a pipeline whose entire purpose is ingesting untrusted third-party documents. Its backing store is worse: `setup.sh:192-199` runs FalkorDB with `-p 6379:6379`, binding an unauthenticated database to every interface on the machine, from an image pinned to `:latest`. Anyone on the author's network can read and write the editorial knowledge graph.

The Graphiti integration is also configured to fail quietly. `install_opencode_json()` hardcodes `--group-id novels` as the fallback group, while `AGENTS.md` requires per-series group identifiers and warns that omitting the `group_id` parameter causes writes to fall back to the default and become unretrievable. The `story-memory` skill documents that warning correctly and then, at line 52, demonstrates a `search_nodes` call with no `group_ids` argument — teaching the exact mistake it warns against. Its FalkorDB recovery instruction assumes a container named `falkordb` exists, and its write-verification step has no timeout, no retry, and no defined behaviour on failure.

## What Changes

**BREAKING**: Mem0 is removed. Installations that provisioned it will have it removed on upgrade, along with its configuration entry and its API key prompt.

- Remove Mem0 entirely: the install step, the key prompt, the generated configuration entry, and all documentation references.
- Make AI Writers Workshop and Graphiti opt-in, declined by default, with Graphiti labelled experimental and its documented security limitations stated at the point of choice.
- Bind FalkorDB to the loopback interface only, and pin its image version.
- Require every skill whose function depends on an MCP server to define its behaviour when that server is absent, and to degrade rather than fail.
- Correct the `story-memory` example that omits `group_ids`, and define failure handling for graph writes.
- Stop assuming a specific container name when recovering the graph store.
- Ensure a component the user declined is never marked enabled in the generated configuration.

## Capabilities

### New Capabilities

- `mcp-provisioning`: Opt-in provisioning of optional MCP servers, with loopback-only service binding, accurate enablement state, and required graceful degradation in every dependent skill.

## Impact

- **Affected specs**: `mcp-provisioning` (new).
- **Affected code**: `setup.sh` (`install_docker_falkordb`, `install_mcp_servers`, `configure_api_keys`, `install_opencode_json`); `lib/platform.sh` (`NF_MEM0_BIN` and related paths); `.opencode/skills/story-memory/SKILL.md`; `.opencode/skills/narrative-workshop/SKILL.md`; `AGENTS.md` (knowledge graph and workshop sections); `README.md` (component list, prerequisites, cost claims).
- **Affected users**: Mem0 is removed from existing installations. Graphiti and AI Writers Workshop remain installed where already present, but become opt-in for new installations. FalkorDB is rebound to loopback, which will break any setup deliberately accessing it from another machine.
- **Risk**: Medium. Removing a component and rebinding a service are both user-visible. The security exposure being closed justifies both.
