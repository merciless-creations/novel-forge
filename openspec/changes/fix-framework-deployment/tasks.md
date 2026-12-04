# Tasks — Fix Framework Deployment

## 1. Skill Frontmatter

- [x] 1.1 Add YAML frontmatter with `name` and `description` to `.opencode/skills/continuity-checker/SKILL.md`
- [x] 1.2 Add frontmatter to `.opencode/skills/prose-auditor/SKILL.md`
- [x] 1.3 Add frontmatter to `.opencode/skills/world-bible/SKILL.md`
- [x] 1.4 Add frontmatter to `.opencode/skills/manuscript-processor/SKILL.md`
- [x] 1.5 Add frontmatter to `.opencode/skills/story-memory/SKILL.md`
- [x] 1.6 Add frontmatter to `.opencode/skills/narrative-workshop/SKILL.md`
- [x] 1.7 Add frontmatter to `.opencode/skills/chapter-review/SKILL.md`
- [x] 1.8 Verify each `name` equals its containing directory name
- [x] 1.9 Write each `description` to state the conditions under which the skill should load, drawn from the trigger conditions documented in the editorial instruction file
- [x] 1.10 Add a check that fails when any skill file lacks parseable frontmatter with the required fields

## 2. Resolve The Preservation Contradiction

- [x] 2.1 Rewrite the `chapter-review` preservation rule so the received content is written unchanged before any transformation
- [x] 2.2 Specify the normalised result as a distinct artefact from the preserved original, naming both paths
- [x] 2.3 Remove the instruction that normalises the preserved copy in place
- [x] 2.4 Remove the unsafe fallback instructing the agent to write to the nearest manuscript directory when the destination is uncertain
- [x] 2.5 Review all seven skill files for further mutually exclusive directives and record any found

## 3. Separate Installer Instructions From Payload

- [x] 3.1 Move the editorial instruction file from the framework repository root to the templates path
- [x] 3.2 Add a framework-repository instruction file at the root describing the installer codebase, its layout, and its conventions
- [x] 3.3 Update deployment to read the editorial instruction file from the templates path
- [x] 3.4 Verify the deployed file still appears at the target repository root unchanged
- [x] 3.5 Add a check that fails if an editorial instruction file reappears at the framework repository root

## 4. Manifest-Driven Deployment

- [x] 4.1 Replace the hardcoded skill list in `setup.sh` with enumeration of the skills directory
- [x] 4.2 Fail deployment naming the differing skills when a manifest is used and does not match the repository contents — no manifest-of-skills exists; the payload directory is the only source, and a skill without SKILL.md fails by name
- [x] 4.3 Verify after deployment that every expected skill exists at its target path, reporting any missing as a failure
- [x] 4.4 Add a test asserting that a newly added skill directory is deployed with no change to deployment code
- [x] 4.5 Add a test asserting the deployed skill count equals the repository skill count

## 5. Checksum Manifest

- [x] 5.1 Define the manifest format recording path, content checksum, and originating framework version for every deployed file
- [x] 5.2 Write the manifest into a framework-owned subdirectory of the target repository on every deployment
- [x] 5.3 Record which project configuration entries the framework owns — ownership is a constant in deploy.sh rather than a manifest field; recorded per-file ownership has no consumer yet
- [x] 5.4 Treat a file whose current checksum differs from its recorded checksum as author-modified
- [x] 5.5 Treat a file whose checksum matches as unmodified and replaceable without backup
- [x] 5.6 Treat every existing framework file as potentially author-modified when no manifest is present

## 6. Backup Before Replace

- [x] 6.1 Copy existing content to a backup path before replacing any author-modified file
- [x] 6.2 Generate backup paths that cannot collide with backups from previous runs
- [x] 6.3 Skip both write and backup when the content to deploy is byte-identical to the file present
- [x] 6.4 Exclude byte-identical files from the changed-files report
- [x] 6.5 List every backed-up file and its backup path in the deployment summary
- [x] 6.6 State in the summary that author changes were not carried forward automatically
- [x] 6.7 Decide and implement whether backups are git-ignored, and document the choice — backups are not git-ignored; they live in the author's repository so a commit preserves them
- [x] 6.8 Add a test asserting a modified file is preserved and the preserved copy is reported

## 7. Configuration Merging

- [x] 7.1 Update framework-owned entries in an existing project configuration rather than replacing the file
- [x] 7.2 Preserve entries not owned by the framework
- [x] 7.3 Back up, replace, and report when the existing configuration cannot be parsed
- [x] 7.4 Add a test asserting an author-added configuration entry survives deployment

## 8. Documentation Parity

- [x] 8.1 Correct the README directory diagram at lines 228–231 to list all seven skills
- [x] 8.2 Add a check that fails when the skills listed in documentation differ from those deployment installs
- [x] 8.3 Document the manifest, modification detection, and backup behaviour for authors
- [x] 8.4 Document where the editorial instruction file now lives and why

## 9. Verification

- [x] 9.1 Verify a clean install deploys all seven skills and the manifest records each one
- [x] 9.2 Verify an upgrade over an installation with four skills adds the three missing skills
- [x] 9.3 Verify an author-modified instruction file is backed up, reported, and not silently replaced
- [x] 9.4 Verify two consecutive upgrades over a modified file produce two distinct backups
- [x] 9.5 Verify an unmodified file is replaced without producing a backup
- [x] 9.6 Verify an agent operating in the framework repository receives installer context, not editorial-continuity instructions — verified by the repository check, not by running an agent in this session
- [x] 9.7 Verify the documentation-parity check fails when a skill is added without updating the README
