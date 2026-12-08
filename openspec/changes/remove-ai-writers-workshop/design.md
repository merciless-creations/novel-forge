## Context

AI Writers Workshop is currently an optional component selected interactively or with `--with-ai-writers-workshop`. Setup clones a pinned repository into `~/.local/share/mcp-servers/ai_writers_workshop`, records the selection, pin, owned path, and ownership token in the install marker, writes the same token to `.novel-forge-owner` inside the checkout, verifies a Python MCP server, and generates an `ai-writers-workshop` entry in the author's `opencode.json`. The editorial payload then teaches `narrative-workshop` to call that server and defines degraded behavior when it is missing.

This is architecturally backward. Novel Forge's declared boundary assigns prose generation to Sudowrite and keeps the forge in continuity and structural editorial work, while most exposed workshop tools generate or create prose artifacts. The useful upstream reference is under 7 KB and consists principally of two familiar narrative patterns. Retaining it through a Python server with floating dependencies, a background MCP process, and network installation creates more supply-chain and operational surface than reference capability.

An upgrade does not run `setup_novels_repo`; `upgrade_install` dispatches registered migrations. Therefore removing generated configuration only from fresh-install code cannot reach an existing author's repository. Configuration merging also makes ordering important: `nf_merge_config` removes every current MCP key named in `NF_DEPLOY_OWNED_MCP`, then overlays the generated value for those owned keys. Once `ai-writers-workshop` leaves that ownership list, a normal merge intentionally treats any surviving entry as author-owned and preserves it. The migration must perform the one-time withdrawal before ongoing deployment relinquishes that key.

The same routing constraint applies to the replacement payload: upgrades do not run normal editorial payload deployment. The `0.10.0` migration must explicitly deploy the new reference, rewritten skill, and revised `AGENTS.md` before it withdraws the server. This follows `migrate_0_4_0_deploy_every_skill`, which re-runs `nf_deploy_file` during upgrade so manifest ownership and backup-before-replace behavior still apply. Direct uninstall has the opposite constraint: it runs neither normal deployment nor migrations, so the current ownership-safe legacy checkout cleanup must remain reachable from `--uninstall` even after fresh-install provisioning is removed.

Removal is constrained by the repository's non-destruction rule. Existing installs have a two-sided ownership proof for the checkout: the install marker records both path and token, and the checkout contains the token in `.novel-forge-owner`. Configuration is mixed framework/author state, so only the named MCP entry may be removed and the original file must be backed up.

## Goals / Non-Goals

**Goals:**

- Remove every fresh-install, selection, pinning, verification, configuration, status, and documentation path for AI Writers Workshop.
- Reach already-installed repositories through an idempotent `0.10.0` migration registered after the current `0.9.0` migration.
- Deploy the replacement reference, rewritten skill, and revised instruction file through `nf_deploy_file` before the migration withdraws any server state.
- Remove only checkouts proven to have been created by Novel Forge and preserve uncertain or author-owned paths.
- Keep ownership-safe legacy checkout cleanup in direct uninstall for pre-removal installs that have not run migrations.
- Withdraw only the framework's `ai-writers-workshop` configuration entry while preserving unrelated author configuration.
- Replace the useful reference capability with a framework-owned, offline document covering only the Hero's Journey and transformation-pattern structural stages, deployed under the existing manifest/backup policy and read directly by `narrative-workshop`.
- Preserve the adapted MIT source's provenance, copyright notice, and complete licence text with every copy of the local reference.
- Remove the obsolete server-absence degraded path and retain the product boundary against prose generation.
- Make the upgrade result truthful and visible without requiring an interactive removal prompt.

**Non-Goals:**

- Vendor, fork, merge, or continue maintaining the upstream Python server.
- Reproduce upstream output stories, server code, system-prompt essays, or the full set of generation tools.
- Expand Novel Forge into prose, scene, outline, character, or project generation.
- Remove or redesign Graphiti or any other optional component.
- Delete a checkout whose Novel Forge ownership cannot be established from both recorded and on-disk evidence.
- Preserve compatibility for the withdrawn `--with-ai-writers-workshop` flag or MCP configuration key.
- Preserve server-backed archetype lookup, plotline lookup, or dynamic MCP analysis that the local reference does not contain.

## Decisions

### Remove automatically when ownership is proven; do not ask

The migration will not prompt before removal. This follows the Mem0 precedent: a component withdrawn by the framework is removed during upgrade rather than turned into an interactive product decision. Prompting would make non-interactive upgrades incomplete and would preserve a capability the product has already decided not to support.

This design is stricter than Mem0 for destructive filesystem state. Mem0 left its binary because no record proved Novel Forge installed it. AI Writers Workshop has explicit ownership metadata, so its checkout is removable only when all three statements hold: the install marker records the expected path, the marker records an ownership token, and the checkout's `.novel-forge-owner` contains exactly that token. Any absent or mismatched evidence causes preservation plus a warning.

**Rejected:** ask every user before removal. This would turn a framework migration into an optional cleanup, strand unsupported runtime state, and fail in unattended upgrades.

**Rejected:** remove any directory at the conventional path. A conventional pathname is not proof of ownership and could destroy a user's independent checkout.

### Report actual removal or preservation in the upgrade output

The migration will report a concise summary when it changes or deliberately preserves state. This follows Mem0's visible-removal precedent and the wider rule never to report success that was not verified. It will name the configuration backup, report a removed owned checkout, or explain why an existing checkout was preserved. If there was no component state, it emits no removal claim.

**Rejected:** silent removal. The component was explicitly selected by some users and its disappearance is user-visible even though no confirmation is required.

### Use a dedicated registered migration as the existing-install route

Add `0.10.0:migrate_0_10_0_remove_ai_writers_workshop` after the `0.9.0` entry. The migration is idempotent and fails before version advancement if configuration cannot be safely parsed or rewritten. It performs these operations:

1. Deploy `templates/references/narrative-patterns.md` to `.opencode/references/narrative-patterns.md`, `templates/skills/narrative-workshop/SKILL.md` to `.opencode/skills/narrative-workshop/SKILL.md`, and `templates/AGENTS.md` to `AGENTS.md` through `nf_deploy_file`. Each call updates the deployment manifest and backs up an author-edited destination before replacement.
2. Stop immediately if any replacement file cannot be deployed; do not alter MCP configuration, checkout state, or obsolete marker keys.
3. Validate `opencode.json`; if the named MCP entry exists, back up the file using the established unique backup path, remove only that entry with `jq`, and atomically replace the original.
4. Examine the expected checkout. Remove it only through the path-and-token ownership proof. Preserve and report it otherwise.
5. Clear obsolete marker keys: selection, pin, owned checkout path, and owned checkout token.
6. Report verified changes and preservation warnings through normal migration output.

The dispatcher already records the target version only after the migration returns success, so a failure remains resumable. Missing entries or directories are successful no-ops.

This ordering is a hard migration invariant: an existing user must never lose the server while retaining the old server-dependent skill. A sandboxed upgrade test starts from a complete `0.9.0`-shaped installation, including old `AGENTS.md`, old skill, selected component metadata, MCP entry, owned checkout, and deployment manifest; after upgrade it proves the reference exists, the rewritten skill resolves every cited section against it, all three replacement files are manifest-recorded, and only then verifies the old runtime state is gone.

**Rejected:** rely on a later `nf_merge_config` call. Upgrades do not run the fresh repository setup path, and removing the key from `NF_DEPLOY_OWNED_MCP` causes future merges to preserve rather than withdraw it.

**Rejected:** withdraw the server first and deploy its replacement later in the migration. A deployment failure would strand the installed skill with neither its former server nor its local reference.

### Keep legacy owned-checkout cleanup in direct uninstall

Fresh-install removal does not remove the compatibility responsibility of `--uninstall`. Uninstall does not dispatch migrations, so it retains a legacy AI Writers Workshop target sourced from pre-removal install-marker metadata. The target uses the same expected-path plus matching-token proof as migration withdrawal. Proven framework-owned state is enumerated and removed; missing or mismatched ownership evidence preserves the path and produces a warning. No new install, repair, status, or selection surface is retained.

The migration and uninstall will share the same withdrawal helper if that fits the existing library boundaries; otherwise both call the same lower-level ownership-check routine. In either structure there is one ownership predicate and one set of preservation outcomes. A sandboxed scenario creates a `0.9.0`-shaped install and invokes the new installer directly with `--uninstall`, without first upgrading, to prove the checkout is removed only when ownership is established.

**Rejected:** remove the workshop from uninstall enumeration with the rest of its fresh-install surface. That orphans framework-owned checkouts for users who uninstall directly from `0.9.0` state.

**Rejected:** make uninstall run all pending migrations. Uninstall should not deploy replacement editorial payload merely to remove an installation, and changing its lifecycle semantics is unnecessary for this compatibility cleanup.

### Relinquish configuration ownership only after specifying one-time withdrawal

`ai-writers-workshop` leaves `NF_DEPLOY_OWNED_MCP` because the framework will no longer generate or continuously reconcile that MCP key. The migration explicitly owns the transition from framework-managed to absent. All other keys in `opencode.json`, including author MCP entries, survive unchanged.

This makes steady-state ownership honest: the list contains only keys the current framework may rewrite or withdraw. It also avoids leaving a dead key in the list indefinitely solely to clean old installs.

### Replace the server with one editable deployed reference document

Create `templates/references/narrative-patterns.md` containing only the structural stages and review vocabulary for the Hero's Journey and transformation pattern retained from the small upstream reference files. Deploy it as `.opencode/references/narrative-patterns.md` through `nf_deploy_file`, so it receives the same checksum manifest and backup behavior as other editable editorial payload. `narrative-workshop` names and reads that exact file directly, then combines it with the author's outline, manuscript, and canon sources. Repository tests parse every reference path and section cited by the rewritten skill and require each target to exist in the deployed document.

The document is local, offline, framework-versioned, inspectable, and diffable. It contains no executable code and requires no package manager. The skill's server tools, examples, MCP terminology, and degraded-server section are removed; absence of a server is now the normal complete behavior, not degradation.

The replacement does not retain character-archetype lookup, plotline lookup, or dynamic MCP analysis. Those promises are removed from the skill and `AGENTS.md` because no corresponding local content or runtime exists. Static comparison of author material against the two shipped pattern stage sets is the complete retained capability.

**Rejected:** vendor the upstream repository. Most of its tree is output, Python runtime, and prompt material outside the product boundary; vendoring preserves the cost and ownership burden the change removes.

**Rejected:** merge upstream logic into shell or a new local service. A service is unnecessary for a static reference and would recreate runtime and verification surface without adding capability.

**Rejected:** rely on the model's general knowledge alone. A versioned local document gives reviews a stable, inspectable reference and preserves the useful capability without pretending model recall came from a source.

### Treat the reference as editorial guidance, not generation authority

The replacement supports pattern-stage lookup and structural vocabulary only. It does not reproduce generation tools or encourage agents to create scenes, outlines, characters, projects, or prose. The skill continues to subordinate generic narrative patterns to accepted author sources and creative intent.

This deliberately closes the capability gap that belongs inside Novel Forge while dropping capabilities the product promises not to offer.

### Adapt upstream material and carry its MIT notice in the same document

The reference is an adaptation, not a clean-room rewrite. Before copying or paraphrasing any retained pattern material, implementation records the upstream repository URL, pinned commit, copyright notice, and complete MIT licence text in an `Attribution and License` appendix in `templates/references/narrative-patterns.md`. Because the appendix is inside the deployed reference rather than only in repository-level documentation, every installed copy remains attributable and licensed with the adapted content.

This task precedes content adaptation. Tests verify the deployed document carries the provenance fields, upstream copyright notice, and complete licence text; they do not pin explanatory prose outside the notice itself.

**Rejected:** describe the document as written from scratch. Its selected structure derives from the pinned upstream data, so clean-room language would be inaccurate and would discard the upstream licence obligation rather than satisfy it.

**Rejected:** keep attribution only in `README.md` or an implementation comment. Either can be separated from the deployed adapted material.

### Keep a withdrawn-component tombstone without implying a credential

Retain an AI Writers Workshop tombstone entry in `mcp-components.conf` using that inventory's withdrawn-component convention. The entry records that selection, pin, checkout ownership, and MCP configuration were retired in `0.10.0`; it is not an active provisioned component and does not preserve an install path. There is no provider credential to migrate or remove, so the migration and tasks contain no credential work.

## Risks / Trade-offs

- **An older install may lack complete ownership metadata.** → Preserve the checkout and report the missing proof; never infer ownership from path alone.
- **Removing the MCP key from `NF_DEPLOY_OWNED_MCP` too early could preserve stale configuration.** → Make the registered migration the explicit one-time withdrawal path and test upgrades from a selected pre-`0.10.0` install.
- **Replacement deployment could fail midway.** → Deploy all three files before withdrawal, stop before runtime removal on any deployment failure, and rely on idempotent `nf_deploy_file` behavior when the migration resumes.
- **Direct uninstall can bypass migration cleanup.** → Retain the legacy ownership-safe uninstall target and test a direct uninstall from a `0.9.0`-shaped install.
- **Invalid author configuration can block the migration.** → Match the Mem0 precedent: diagnose and stop rather than guess, overwrite, or report success; the prior framework version remains recorded.
- **The local reference is narrower than the old skill promises.** → Name the two retained pattern sets and explicitly remove archetype, plotline, and dynamic MCP analysis claims. Tests require every skill citation to resolve to a real local section.
- **Adaptation can separate upstream material from its legal notice.** → Put provenance, copyright, and complete MIT text in the reference itself before adaptation begins, then verify every deployed copy retains it.
- **Deployment may replace an author-edited local reference.** → Use the existing manifest checksum and backup mechanism, which preserves edits and reports the backup before installing the framework version.
- **Removing the checkout is not automatically reversible.** → Configuration is backed up; checkout removal is limited to a reproducible, framework-owned clone. Rollback to an older framework requires its old installer and pinned source, but the migration will not retain an unsupported executable tree merely as a rollback cache.
- **Tests may overfit text rather than behavior.** → Test machine-consumed configuration, marker state, ownership outcomes, offline file availability, and skill workflow; do not pin explanatory prose.

## Migration Plan

1. Record upstream provenance, copyright, and the complete MIT licence in the reference appendix before adapting the retained Hero's Journey and transformation-pattern material.
2. Revise the skill and editorial instructions to cite only sections that exist in the local reference and to remove archetype, plotline, and dynamic MCP analysis promises.
3. Add the `0.10.0` migration so it deploys the reference, skill, and `AGENTS.md` through `nf_deploy_file` before any withdrawal, then test the full replacement-first upgrade from a `0.9.0`-shaped install.
4. Add and test shared ownership-safe withdrawal for migration and direct uninstall, including valid configuration, invalid configuration, absent state, matching ownership, and each ownership-proof failure.
5. Remove fresh-install selection, install, verification, generated configuration, pins, paths, and documentation for AI Writers Workshop while retaining a withdrawn-component inventory tombstone and the legacy direct-uninstall target.
6. Remove `ai-writers-workshop` from `NF_DEPLOY_OWNED_MCP` in the same release as the migration.
7. Bump the framework version so installations at `0.9.0` run the migration, then run lint, checks, unit tests, strict OpenSpec validation, sandboxed upgrade coverage, and direct-uninstall coverage.

Rollback restores `opencode.json` from the named migration backup and uses the prior framework release if the external component must temporarily return. A preserved unowned checkout needs no rollback. An ownership-proven checkout is not restored automatically because the new framework neither supports nor configures it.

## Open Questions

None. Product scope, retained and removed capability, adaptation and licence handling, replacement-first migration ordering, direct-uninstall compatibility, removal consent, reporting behavior, ownership proof, and replacement architecture are decided by this change.
