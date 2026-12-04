# Fix Framework Deployment

## Why

The repository ships seven editorial skills. `setup.sh` installs four of them. The deployment loop at `setup.sh:421` enumerates `continuity-checker prose-auditor world-bible manuscript-processor` by hand, so `story-memory`, `narrative-workshop`, and `chapter-review` are never copied into the user's novels repository.

The consequences are not cosmetic. `AGENTS.md` references those three skills thirteen times and instructs the agent to *"Load this skill at the start of every editorial session"* for `story-memory`. Every installation therefore ships an instruction set that mandates loading a file that does not exist, while the knowledge-graph protocol, the narrative-pattern reference, and the review orchestrator — including its preservation rule, the one guarantee that pasted prose survives before anything can edit it — are absent. The README's own directory diagram at lines 228–231 lists the same four skills, so the documentation encodes the bug rather than revealing it.

A hardcoded list is also the wrong mechanism. Adding a skill to this repository does not deploy it, and nothing fails when the list and the directory diverge. The current divergence has existed long enough to be documented as correct.

The update path is separately destructive. `setup.sh:400-405` copies `AGENTS.md` and `AI Prompt.md` over whatever is in the novels repository, and `install_opencode_json()` clobbers `opencode.json`, with no backup, no diff, no modification check, and no version marker. An author who tuned their prose rules — exactly the customization the framework invites by shipping editable Markdown — loses that work on the next run. The pattern for doing this correctly already exists one block away: `.gitignore` is written only when absent.

Finally, the editorial `AGENTS.md` sits at the installer repository root, where it is payload destined for `~/novels` but is also loaded by OpenCode as the operating instructions for this repository. A contributor agent sent to fix `setup.sh` is first told it is a brutal continuity editor forbidden from generating code.

## What Changes

- Replace the hardcoded skill list with manifest-driven deployment, so every skill present in the repository is installed and divergence is impossible.
- Add YAML frontmatter with `name` and `description` to all seven skill files, which currently have none.
- Record a checksum manifest of deployed framework files so modification can be detected rather than assumed.
- Back up author-modified framework files before replacing them, and report what was preserved and where.
- Move the editorial `AGENTS.md` out of the installer repository root into `templates/`, so contributor agents receive installer context instead of editorial-continuity instructions.
- Resolve the internal contradiction in `chapter-review` between writing pasted prose verbatim and normalising it, and add a rule that deployed instructions must not contain mutually exclusive directives.
- Correct the README directory diagram to list all seven skills.

## Capabilities

### New Capabilities

- `framework-deployment`: Manifest-driven deployment of framework instruction files and skills, with modification detection, backup before replacement, and separation between installer-repository instructions and deployed payload.

## Impact

- **Affected specs**: `framework-deployment` (new).
- **Affected code**: `setup.sh` (`setup_novels_repo`, `install_opencode_json`); all seven files under `.opencode/skills/*/SKILL.md`; `AGENTS.md` (relocated to `templates/`); `README.md` (directory diagram, lines 228–231).
- **Affected users**: Installations currently missing three skills gain them on upgrade. Authors who customised `AGENTS.md`, `AI Prompt.md`, or `opencode.json` will have those files backed up rather than silently replaced; prior runs may already have destroyed such customisations, which this change cannot recover.
- **Risk**: Low. The deployment mechanism changes, the deployed content is additive, and the destructive path is replaced by a backing-up one.
