# Design — Fix Framework Deployment

## Context

Deployment currently works by copying a hand-maintained list of paths. That mechanism has already failed: three of seven skills were never added to the list, the README diagram was written from the list rather than from the directory, and nothing detected the divergence. The same copy loop also overwrites `AGENTS.md`, `AI Prompt.md`, and `opencode.json` unconditionally, which means the framework destroys author customisation of files it explicitly invites the author to customise.

Two structural facts constrain the fix. First, the deployed artefacts are plain Markdown and JSON in a git repository the author owns — the framework is a guest there, and cannot assume any file it wrote is still the file it wrote. Second, the editorial `AGENTS.md` at the framework repository root is simultaneously payload and active instruction: OpenCode loads it for anyone working in this repository, which is why a contributor agent is told it is a continuity editor forbidden from writing code.

A third issue surfaces only once the missing skills are actually deployed. `chapter-review` instructs the agent to write pasted prose verbatim and, nine lines later, to normalise em-dashes and collapse blank lines. That contradiction has been harmless because the skill was never installed. Deploying it makes the contradiction live.

## Goals / Non-Goals

**Goals:**

- Make it structurally impossible for a skill to exist in the repository and not be deployed.
- Detect author modification before overwriting, and preserve what the author wrote.
- Separate installer-repository instructions from deployed payload.
- Make deployed skills self-describing so an agent can decide when to load them.
- Resolve the preservation-versus-normalisation contradiction before the skill ships.

**Non-Goals:**

- Three-way merge of author modifications with framework updates. Backing up and reporting is the proportionate behaviour for prose instruction files; a merge algorithm for Markdown that the author must then review is more machinery for a worse outcome.
- Recovering customisations destroyed by prior runs. They are gone; the change prevents recurrence.
- Versioning the deployed instruction files independently of the framework. The framework version is the only version that matters here.
- Redesigning skill content. This change fixes deployment mechanics and one blocking contradiction; substantive skill rewrites belong with the validator work.

## Decisions

### Deployment derives from the repository, not from a list

The deployed set is enumerated from the skills directory. If a manifest exists for other reasons, it is verified against the directory and a mismatch is a hard failure. The property being bought is that adding a skill requires no deployment-code change and omitting one is impossible, which is precisely the property the hardcoded list lacked.

**Rejected**: keeping the list and adding a test that compares it to the directory. The test would have caught this bug, but it leaves a redundant source of truth whose only purpose is to be checked against the real one.

### Modification detection uses recorded checksums, not timestamps

A manifest records each deployed file's content checksum and the framework version that wrote it. On the next run, a file whose checksum still matches is framework content and may be replaced freely; a file whose checksum differs is author content and is backed up first. Timestamps are unusable here because git checkout, clone, and copy operations all rewrite them.

The absent-manifest case — every installation predating this change — resolves to "treat everything as modified". That over-backs-up on first upgrade, producing some unnecessary backup files. That is the correct direction to err.

### Backups live in the target repository with non-colliding names

The author must be able to find what was preserved without knowing framework internals, so backups stay beside the content in the repository the author already works in, and are listed explicitly in the deployment summary. Each backup is uniquely named so a second upgrade cannot destroy the first upgrade's preserved copy — a backup system that overwrites its own backups is the failure mode this change exists to prevent, reproduced one level down.

### Configuration is merged by ownership, not replaced

`opencode.json` is the one deployed artefact with a structure the framework can reason about. The manifest records which entries the framework owns; those are updated, everything else survives. An unparseable configuration falls back to backup-and-replace, because guessing at the structure of a broken file is worse than an honest report.

### The editorial instruction file moves to `templates/`

Payload belongs with payload. Relocating it fixes the contributor-agent confusion as a side effect of putting the file where it structurally belongs, and the framework repository root is then free to carry instructions describing the installer codebase. Deployment reads from `templates/` and still writes to the target repository root, so nothing changes for the author.

**Rejected**: leaving the file in place and adding a disclaimer at the top for agents working on the framework. A file whose first job is to explain that it does not apply to you is a file in the wrong place.

### Preservation is resolved by sequencing, not by precedence

The contradiction is dissolved rather than adjudicated: the received content is written unchanged first, and normalisation produces a separate artefact from that preserved original. Both instructions then survive, operating on different files at different times. Choosing one instruction over the other would discard either the durability guarantee or the formatting convention, and both were wanted.

## Risks / Trade-offs

**Deploying three previously absent skills changes agent behaviour.** `story-memory` introduces a mandatory session-start query sequence against a knowledge graph that may not be provisioned; `chapter-review` introduces a staged pipeline that reorders when reviews run. Mitigated by `trim-mcp-provisioning`, which makes the graph optional and requires skills to degrade when their backing service is absent — that change should land alongside or before this one.

**First upgrade produces spurious backups.** Installations with no manifest treat every file as modified. The summary will list backups for files the author never touched. Accepted as the cost of never guessing wrong in the destructive direction; the summary wording should set the expectation.

**Frontmatter is a new requirement across seven existing files.** Writing descriptions that an agent can match against a task is genuinely harder than it looks, and a bad description is worse than none because it causes wrong loads. Mitigated by reviewing descriptions against the trigger conditions already documented in `AGENTS.md` for each skill.

## Migration Plan

1. Add frontmatter to all seven skill files and resolve the `chapter-review` preservation contradiction. Content-only; no deployment change.
2. Relocate the editorial instruction file to `templates/` and add framework-repository instructions at the root. Update deployment to read from the new path.
3. Replace the hardcoded skill list with directory-derived deployment, and add the documentation-parity check.
4. Add the checksum manifest, modification detection, and backup-before-replace. Installations with no manifest treat all files as modified on this run.
5. Add ownership-based configuration merging.
6. Correct the README directory diagram.

Steps 1 and 2 are independent. Steps 3–5 are the deployment change proper and are best shipped together, since a manifest without directory-derived deployment records the wrong set.

## Open Questions

- **Where do backups live exactly?** Beside the original with a suffix keeps them obvious but clutters the author's repository and shows up in git status. A dedicated backup directory is tidier but less discoverable. Leaning toward a dedicated directory with explicit reporting, since the summary is what makes them findable either way.
- **Should backups be git-ignored?** Ignoring them keeps the author's history clean; tracking them means the preserved copy survives a clone. Probably ignore, since the original is already in git history.
- **Does the manifest belong in the author's repository or in framework configuration?** It describes the author's repository contents, which argues for the former; it is framework bookkeeping the author should never edit, which argues for the latter. Currently specified as the former, inside a framework-owned subdirectory.
