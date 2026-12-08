## Why

Novel Forge explicitly refuses the capability AI Writers Workshop primarily provides. `templates/AGENTS.md` says, under “What You Do NOT Do”, “Generate new prose (that's Sudowrite's job)”; its pipeline assigns prose generation to Sudowrite and Novel Forge to “consistency, continuity, structural integrity.” AI Writers Workshop instead exposes a prose-generation toolkit: `get_pattern`, `get_character_archetype`, `get_guide`, `create_writing_project`, `list_patterns`, `create_custom_pattern`, `create_hybrid_pattern`, `analyze_narrative`, `list_archetypes`, `create_character`, `create_custom_archetype`, `develop_character_arc`, `generate_outline`, `generate_scene`, `compile_narrative`, `find_symbolic_connections`, and `create_custom_symbols`. A component whose capabilities the product explicitly refuses to offer should not be in the install path.

The dependency cost is disproportionate to its reference value. The installer originally targeted `merciless-creations/ai-writers-workshop`, a repository that does not exist (`git ls-remote` returns “Repository not found”); the clone failure was swallowed by `|| true`, so every historical install cloned nothing and still reported success. A hardening pass substituted `https://github.com/angrysky56/ai_writers_workshop.git` at commit `c160a299706dd0cd1dc9ae114b97aba905e9261d`. Direct inspection found a personal-account MIT repository with 6 stars and 1 fork, created 2025-05-13, last pushed 2025-05-15, and unchanged beyond that pinned state. Its 263 blobs comprise 173 `output/` files (203 KB) from the upstream author's test runs, including stories about “post biological existence” and “the quantum gardener”; 29 Python-server files (465 KB); and 29 documentation and system-prompt files (209 KB). The actual reference data is four files under 7 KB: `resources/heroes_journey.json` (427 bytes), `resources/transformation.json` (3.4 KB), `prompts/character_creator.json` (1.6 KB), and `prompts/structure_analyzer.json` (1.4 KB). That is two familiar narrative patterns, while `requirements.txt` leaves `fastmcp`, `fastapi`, `uvicorn`, and `pydantic` floating behind `>=`, so pinning the repository does not pin the installed transitive supply chain. Keeping it means a Python runtime, four floating direct dependencies, an MCP process, a network-dependent install, a dead upstream on a third-party personal account, and a degraded-behaviour path that exists only because the server may be absent.

## What Changes

- **BREAKING**: Remove AI Writers Workshop from fresh installs and withdraw it from existing installations on upgrade.
- Remove its clone and install step, both dependency pins, opt-in prompt, `--with-ai-writers-workshop` selection flag, generated MCP configuration, status and verification paths, component inventory entry, and documentation offers.
- Remove `ai-writers-workshop` from `NF_DEPLOY_OWNED_MCP`; the dedicated migration removes its configuration entry because an upgrade runs migrations rather than `setup_novels_repo` or normal configuration deployment.
- Add an idempotent migration that first deploys the replacement reference, rewritten `narrative-workshop` skill, and revised `AGENTS.md` through `nf_deploy_file`, then removes the checkout only when the install marker path and token agree with the checkout's `.novel-forge-owner` token, withdraws the MCP configuration while preserving unrelated author entries, clears obsolete install-marker metadata, and reports what it removed or deliberately preserved.
- Retain ownership-safe legacy checkout cleanup in direct uninstall so a pre-removal install is not orphaned when uninstall runs without migrations.
- Replace the remote server with a Novel Forge-owned narrative-pattern reference document under `templates/`, deployed and read directly by the `narrative-workshop` skill with no Python, MCP process, network, or degraded-server path. The local document retains only the Hero's Journey and transformation-pattern structural stages; archetype lookup, plotline lookup, and dynamic MCP analysis are removed because the local document does not support them.
- Preserve the MIT-licensed upstream material's provenance, copyright notice, and complete licence text in an attribution-and-licence appendix within the local reference before adapting any source material.
- Update editorial instructions and public documentation to describe the local, offline, framework-versioned reference rather than the removed component.

## Capabilities

### New Capabilities

- `narrative-reference`: A framework-owned, offline reference for the Hero's Journey and transformation-pattern structural stages, consumed directly by the `narrative-workshop` skill without prose generation or an MCP dependency.

### Modified Capabilities

- `mcp-provisioning`: Withdraw AI Writers Workshop from optional provisioning and existing installs while preserving author-owned files and configuration.

## Impact

- **Installer and dependency surface**: `setup.sh`, `pins.env`, component inventory, verification, platform paths, and tests lose the AI Writers Workshop selection, install, configuration, and health-check paths.
- **Upgrade path**: `lib/migrations.sh` gains the sole path that reaches already-installed repositories; before withdrawal it re-runs manifest-backed deployment for the reference, skill, and instruction file, following `migrate_0_4_0_deploy_every_skill`, then follows the Mem0 precedent of automatic, idempotent, explicitly reported removal with the stronger directory ownership proof used for framework-owned MCP checkouts.
- **Direct uninstall**: the no-migration uninstall route retains ownership-safe compatibility cleanup for a checkout recorded by a pre-removal install.
- **Configuration ownership**: `lib/deploy.sh` no longer treats `ai-writers-workshop` as an actively generated MCP entry. The migration, not a later merge, performs the one-time withdrawal while retaining every unrelated author MCP entry.
- **Editorial payload**: `templates/AGENTS.md`, `templates/skills/narrative-workshop/SKILL.md`, and a new document under `templates/` provide only the Hero's Journey and transformation-pattern structural reference locally. The server-absence degraded behaviour and unsupported archetype, plotline, and dynamic MCP analysis promises are removed. The reference itself carries upstream provenance, copyright, and MIT licence text.
- **Documentation**: `README.md` stops offering the component or its flag and describes the local narrative reference where relevant.
- **Users**: New users see no AI Writers Workshop choice. Existing users are not prompted before removal when ownership is proven; upgrades report removal or preservation, matching the Mem0 policy that framework components are withdrawn automatically and visibly while uncertain ownership is preserved.
