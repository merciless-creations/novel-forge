# Tasks — Fix Framework Deployment

## 1. Skill Frontmatter

- [ ] 1.1 Add YAML frontmatter with `name` and `description` to `.opencode/skills/continuity-checker/SKILL.md`
- [ ] 1.2 Add frontmatter to `.opencode/skills/prose-auditor/SKILL.md`
- [ ] 1.3 Add frontmatter to `.opencode/skills/world-bible/SKILL.md`
- [ ] 1.4 Add frontmatter to `.opencode/skills/manuscript-processor/SKILL.md`
- [ ] 1.5 Add frontmatter to `.opencode/skills/story-memory/SKILL.md`
- [ ] 1.6 Add frontmatter to `.opencode/skills/narrative-workshop/SKILL.md`
- [ ] 1.7 Add frontmatter to `.opencode/skills/chapter-review/SKILL.md`
- [ ] 1.8 Verify each `name` equals its containing directory name
- [ ] 1.9 Write each `description` to state the conditions under which the skill should load, drawn from the trigger conditions documented in the editorial instruction file
- [ ] 1.10 Add a check that fails when any skill file lacks parseable frontmatter with the required fields

## 2. Resolve The Preservation Contradiction

- [ ] 2.1 Rewrite the `chapter-review` preservation rule so the received content is written unchanged before any transformation
- [ ] 2.2 Specify the normalised result as a distinct artefact from the preserved original, naming both paths
- [ ] 2.3 Remove the instruction that normalises the preserved copy in place
- [ ] 2.4 Remove the unsafe fallback instructing the agent to write to the nearest manuscript directory when the destination is uncertain
- [ ] 2.5 Review all seven skill files for further mutually exclusive directives and record any found

## 3. Separate Installer Instructions From Payload

- [ ] 3.1 Move the editorial instruction file from the framework repository root to the templates path
- [ ] 3.2 Add a framework-repository instruction file at the root describing the installer codebase, its layout, and its conventions
- [ ] 3.3 Update deployment to read the editorial instruction file from the templates path
- [ ] 3.4 Verify the deployed file still appears at the target repository root unchanged
- [ ] 3.5 Add a check that fails if an editorial instruction file reappears at the framework repository root

## 4. Manifest-Driven Deployment

- [ ] 4.1 Replace the hardcoded skill list in `setup.sh` with enumeration of the skills directory
- [ ] 4.2 Fail deployment naming the differing skills when a manifest is used and does not match the repository contents
- [ ] 4.3 Verify after deployment that every expected skill exists at its target path, reporting any missing as a failure
- [ ] 4.4 Add a test asserting that a newly added skill directory is deployed with no change to deployment code
- [ ] 4.5 Add a test asserting the deployed skill count equals the repository skill count

## 5. Checksum Manifest

- [ ] 5.1 Define the manifest format recording path, content checksum, and originating framework version for every deployed file
- [ ] 5.2 Write the manifest into a framework-owned subdirectory of the target repository on every deployment
- [ ] 5.3 Record which project configuration entries the framework owns
- [ ] 5.4 Treat a file whose current checksum differs from its recorded checksum as author-modified
- [ ] 5.5 Treat a file whose checksum matches as unmodified and replaceable without backup
- [ ] 5.6 Treat every existing framework file as potentially author-modified when no manifest is present

## 6. Backup Before Replace

- [ ] 6.1 Copy existing content to a backup path before replacing any author-modified file
- [ ] 6.2 Generate backup paths that cannot collide with backups from previous runs
- [ ] 6.3 Skip both write and backup when the content to deploy is byte-identical to the file present
- [ ] 6.4 Exclude byte-identical files from the changed-files report
- [ ] 6.5 List every backed-up file and its backup path in the deployment summary
- [ ] 6.6 State in the summary that author changes were not carried forward automatically
- [ ] 6.7 Decide and implement whether backups are git-ignored, and document the choice
- [ ] 6.8 Add a test asserting a modified file is preserved and the preserved copy is reported

## 7. Configuration Merging

- [ ] 7.1 Update framework-owned entries in an existing project configuration rather than replacing the file
- [ ] 7.2 Preserve entries not owned by the framework
- [ ] 7.3 Back up, replace, and report when the existing configuration cannot be parsed
- [ ] 7.4 Add a test asserting an author-added configuration entry survives deployment

## 8. Documentation Parity

- [ ] 8.1 Correct the README directory diagram at lines 228–231 to list all seven skills
- [ ] 8.2 Add a check that fails when the skills listed in documentation differ from those deployment installs
- [ ] 8.3 Document the manifest, modification detection, and backup behaviour for authors
- [ ] 8.4 Document where the editorial instruction file now lives and why

## 9. Verification

- [ ] 9.1 Verify a clean install deploys all seven skills and the manifest records each one
- [ ] 9.2 Verify an upgrade over an installation with four skills adds the three missing skills
- [ ] 9.3 Verify an author-modified instruction file is backed up, reported, and not silently replaced
- [ ] 9.4 Verify two consecutive upgrades over a modified file produce two distinct backups
- [ ] 9.5 Verify an unmodified file is replaced without producing a backup
- [ ] 9.6 Verify an agent operating in the framework repository receives installer context, not editorial-continuity instructions
- [ ] 9.7 Verify the documentation-parity check fails when a skill is added without updating the README
