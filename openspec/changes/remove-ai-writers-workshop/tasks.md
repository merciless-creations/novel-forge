## 1. Local Narrative Reference

- [x] 1.1 Before copying or adapting upstream material, inspect the pinned upstream `LICENSE`, then add an `Attribution and License` appendix to `templates/references/narrative-patterns.md` containing the repository URL, pinned commit, upstream copyright notice, and complete MIT licence text.
- [x] 1.2 Populate `templates/references/narrative-patterns.md` with only the retained Hero's Journey and transformation-pattern structural stages and review vocabulary, excluding archetype lookup, plotline lookup, dynamic MCP analysis, output stories, server code, dependency instructions, and system-prompt essays.
- [x] 1.3 Extend normal editorial payload deployment to install the reference as `.opencode/references/narrative-patterns.md` through `nf_deploy_file` so checksum ownership, author-edit detection, backup, summary reporting, and the embedded licence notice apply.
- [x] 1.4 Rewrite `templates/skills/narrative-workshop/SKILL.md` to read only existing sections of the local reference, preserve author-source authority and the no-generation boundary, and remove MCP tool calls, degraded-server behavior, and unsupported archetype, plotline, and dynamic-analysis promises.
- [x] 1.5 Update `templates/AGENTS.md` to describe the two retained local pattern references and remove AI Writers Workshop server, tool, unavailable-server, archetype, plotline, and dynamic MCP analysis instructions.
- [x] 1.6 Add a repository test that extracts every local-reference path and section cited by `narrative-workshop` and fails unless the deployed path and named content exist in `narrative-patterns.md`.
- [x] 1.7 Add deployment tests proving the reference and its complete attribution appendix are installed, manifest-recorded, usable with no MCP configuration or network, and backed up before an author-edited copy is replaced.

## 2. Fresh-Install Surface Removal

- [x] 2.1 Remove the `--with-ai-writers-workshop` option, selection state, prompt, clone/install/check functions, generated MCP block, marker writes, status text, and installer summaries from `setup.sh` without changing Graphiti behavior.
- [x] 2.2 Remove `NF_WRITERS_WORKSHOP_REPO` and `NF_WRITERS_WORKSHOP_REF` from `pins.env` and remove workshop-only active-provisioning path/state definitions from `lib/platform.sh` and other libraries while retaining the compatibility metadata needed by migration and direct uninstall.
- [x] 2.3 Replace the active AI Writers Workshop entry in `mcp-components.conf` with the file's withdrawn-component tombstone form, recording retirement of selection, pin, checkout ownership, and MCP configuration in `0.10.0` without adding any credential-removal work.
- [x] 2.4 Remove `ai-writers-workshop` from `NF_DEPLOY_OWNED_MCP` in `lib/deploy.sh` after the migration owns the one-time withdrawal behavior.
- [x] 2.5 Update installer, enablement, verification, and end-to-end tests to assert no prompt, clone, Python process, MCP entry, active inventory component, or supported selection flag remains, without removing legacy direct-uninstall coverage.

## 3. Replacement-First Upgrade Migration

- [x] 3.1 Add `0.10.0:migrate_0_10_0_remove_ai_writers_workshop` to the ordered migration registry after `0.9.0`, keeping the migration sourced, idempotent, Bash 3.2-compatible, and result reporting through documented globals or output.
- [x] 3.2 At the start of the `0.10.0` migration, deploy `templates/references/narrative-patterns.md`, `templates/skills/narrative-workshop/SKILL.md`, and `templates/AGENTS.md` to their installed paths through `nf_deploy_file`, following `migrate_0_4_0_deploy_every_skill` so manifest updates and backup-before-replace behavior run during upgrade.
- [x] 3.3 Make any replacement-payload deployment failure stop the migration before MCP configuration, checkout, or obsolete marker state is withdrawn and before the framework version advances.
- [x] 3.4 Implement configuration withdrawal that validates `opencode.json`, creates a unique backup, removes only `.mcp["ai-writers-workshop"]` with `jq`, atomically replaces the file, and fails without version advancement when safe parsing or writing is impossible.
- [x] 3.5 Implement reusable checkout withdrawal that removes the directory only when the install marker's owned path equals the expected checkout path and its token exactly matches `.novel-forge-owner`; preserve and warn on every missing or mismatched proof.
- [x] 3.6 Clear `with_writers_workshop`, `pin_writers_workshop`, `owned_writers_workshop_dir`, and `owned_writers_workshop_token` only after replacement deployment and their corresponding withdrawal work succeed.
- [x] 3.7 Report verified replacement deployment, configuration removal, backup paths, owned-checkout removal, and ownership-based preservation without claiming changes for absent state.
- [x] 3.8 Add a real upgrade-path test starting from a complete `0.9.0`-shaped install; assert the reference, rewritten skill, and revised `AGENTS.md` are deployed and manifest-recorded before withdrawal, every skill citation resolves to local content, unrelated author state survives, `0.10.0` records only after success, and rerun resumes safely after a deployment or withdrawal failure.

## 4. Legacy Direct Uninstall

- [x] 4.1 Retain a legacy AI Writers Workshop uninstall target that invokes the same ownership-safe checkout withdrawal predicate as migration, enumerates and removes a proven framework-owned checkout, and preserves uncertain state without restoring any install, repair, status, or selection surface.
- [x] 4.2 Add direct-uninstall scenarios using a pre-removal `0.9.0`-shaped install without running migrations first; assert a path-and-token-owned checkout is removed, mismatched or missing ownership evidence is preserved and reported, and unrelated author files remain unchanged.

## 5. Documentation And Repository Consistency

- [x] 5.1 Remove the AI Writers Workshop offer, prerequisites, automation flag, install-agent prompt, and MCP framing from `README.md`, describe only the Hero's Journey and transformation-pattern local reference where structural checking is documented, and state that archetype, plotline, and dynamic MCP analysis are no longer provided.
- [x] 5.2 Update repository checks so every shipped skill/reference is inventoried, the withdrawn-component tombstone remains valid, and no check expects AI Writers Workshop pins, active configuration, tools, or credentials.
- [x] 5.3 Search tracked implementation, payload, tests, pins, and documentation for stale AI Writers Workshop runtime references; retain only migration/uninstall compatibility identifiers, the withdrawn-component tombstone, attribution, and historical OpenSpec evidence that remain intentionally necessary.

## 6. Versioning And Verification

- [x] 6.1 Bump `NF_FRAMEWORK_VERSION` to `0.10.0` only after the registered replacement-first migration, legacy direct-uninstall cleanup, and replacement payload are complete.
- [x] 6.2 Run ShellCheck and `bash -n` through `./tests/run-tests.sh lint`, fixing every issue in changed shell code without suppressing warnings.
- [x] 6.3 Run repository shape checks through `./tests/run-tests.sh checks`, including skill frontmatter, payload placement, reference inventory, skill-reference resolution, attribution, tombstone, and documentation coverage.
- [x] 6.4 Run all Bats suites through `./tests/run-tests.sh unit` in sandboxed homes and fix removal, migration, direct-uninstall, deployment, and offline-reference regressions.
- [x] 6.5 Run `./tests/run-tests.sh all` once the targeted checks pass and confirm no test touches a real installation or depends on network access.
- [x] 6.6 Run `openspec validate remove-ai-writers-workshop --type change --strict --no-interactive` and confirm the implemented behavior still matches both capability specs before checking off the change.
