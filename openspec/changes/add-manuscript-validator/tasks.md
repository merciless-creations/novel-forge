# Tasks — Manuscript Validator

## 1. Project Scaffolding

- [x] 1.1 Create the validator source tree with its module definition, entry point, and test layout.
- [x] 1.2 Add a build target producing static binaries for linux-amd64, linux-arm64, darwin-amd64, and darwin-arm64.
- [x] 1.3 Add a test target that runs the full suite with no network access available.
- [x] 1.4 Wire build and test into CI alongside the shell checks from `harden-installer`.
- [x] 1.5 Add a `--version` output that reports the build version and the rule table version.

## 2. Rule Table

- [x] 2.1 Define the rule record: identifier, kind, severity, scope, description, the editorial standard it derives from, and for candidates the bounded claim, exclusions, and threshold.
- [x] 2.2 Implement the registry that both code-backed invariants and declarative candidate rules register into.
- [x] 2.3 Fail at startup when any registered rule has no recorded kind.
- [x] 2.4 Fail at startup when any candidate rule has no bounded claim.
- [x] 2.5 Fail at startup when any candidate rule has no threshold or no recorded measurement.
- [x] 2.6 Add a command that prints the rule table in machine-readable form.

## 3. Findings Model

- [x] 3.1 Define the finding record matching the format specified by `add-canon-promotion-boundary`: identifier, rule, kind, severity, path, location range, matched text, justifying source.
- [x] 3.2 Implement identifier derivation from rule, series-relative path, normalised matched text, and a normalised context window.
- [x] 3.3 Implement ordinal disambiguation for identical matches with identical context within one file.
- [x] 3.4 Assign candidates the advisory severity and invariant violations the severity their rule declares.
- [x] 3.5 Add tests: identifier survives an unrelated edit; two matches of one rule in one file differ; a corrected finding's identifier disappears.

## 4. Series And File Discovery

- [x] 4.1 Locate the series manifest from any path within a series and resolve the series root.
- [x] 4.2 Parse the manifest and resolve every declared canon, lore, outline, and manuscript path.
- [x] 4.3 Report a violation for any manifest-referenced path that does not exist.
- [x] 4.4 Report a finding for any manuscript directory present but not declared in the manifest.
- [x] 4.5 Stop series-scoped checks and report a violation when the manifest is malformed.
- [x] 4.6 Support invocation on a single file, a book, or a whole series.

## 5. Front Matter Invariants

- [x] 5.1 Parse front matter and report a violation with parse location when it is not well-formed YAML.
- [x] 5.2 Suppress downstream field findings for a file whose front matter failed to parse.
- [x] 5.3 Check every required field is present and report the field name when absent.
- [x] 5.4 Check enumerated fields against their permitted sets and report the permitted values on failure.
- [x] 5.5 Validate the filename against the chapter naming pattern and report the expected pattern on failure.
- [x] 5.6 Compare the filename's chapter number against the front matter's and report both values when they differ.

## 6. Word Count Invariant

- [x] 6.1 Implement body extraction that excludes front matter.
- [x] 6.2 Implement and document a stable word-counting method.
- [x] 6.3 Compare the computed count against the declared count with a configurable tolerance.
- [x] 6.4 Report declared value, computed value, and tolerance on failure.
- [x] 6.5 Add tests covering within-tolerance, outside-tolerance, and absent-declaration cases.

## 7. Sequencing Invariants

- [x] 7.1 Collect a book's manuscript files as a set and extract their chapter numbers.
- [x] 7.2 Report duplicate chapter numbers naming every colliding path.
- [x] 7.3 Report gaps within the drafted range.
- [x] 7.4 Apply the framework's documented conventions for chapters outside the ordinary numeric range and exclude them from sequence findings.
- [x] 7.5 Report a violation when a file's front matter names a book the manifest does not declare.

## 8. Canon Term Matching

- [x] 8.1 Load declared canon terms and their permitted variants from the series canon files.
- [x] 8.2 Match manuscript occurrences that differ from the declared spelling by case or form.
- [x] 8.3 Exclude occurrences matching a declared variant.
- [x] 8.4 Report the declared form, the observed form, and the location, without asserting which is correct.
- [x] 8.5 Add tests for exact match, case variation, declared-variant exemption, and a term absent from canon.

## 9. Sentence Segmentation

- [x] 9.1 Build a fixture set of hard cases: abbreviations, initials, ellipses, decimals, dialogue with internal terminal punctuation, and quoted fragments.
- [x] 9.2 Implement the segmenter and assert it against the fixture set.
- [x] 9.3 Record the segmenter's measured accuracy on the fixture set.
- [x] 9.4 Make every sentence-scoped rule record that its accuracy is bounded by the segmenter's.
- [x] 9.5 Implement dialogue-versus-narration partitioning and report scope as uncertain when boundaries cannot be resolved.

## 10. Candidate Rules

- [x] 10.1 Implement sentence-opener detection scoped to narration, resolving character names, aliases, and titles from canon.
- [x] 10.2 Report reduced coverage when canon character names are unavailable, and never infer names from the manuscript.
- [x] 10.3 Implement conjunction-opener detection scoped to narration.
- [x] 10.4 Implement adverb detection with the documented exclusion list for non-adverbial words ending in the same suffix.
- [x] 10.5 Implement filter-verb detection with a term list containing only sensory verbs, removing the modal and the non-sensory entries currently listed.
- [x] 10.6 Implement passive-construction detection using a past-participle lexicon that covers irregular forms, and assert it matches every example the editorial standards publish.
- [x] 10.7 Implement dialogue-tag detection scoped to dialogue attribution, including tag-plus-adverb constructions.
- [x] 10.8 Implement filler-word detection with its bounded claim stating the constructions in which each term is ordinary.
- [x] 10.9 Implement worn-phrase detection with a list purged of neutral grammatical fragments, and record the admission criterion for new entries.
- [x] 10.10 Add a check that fails when a rule's term list contains a term outside the category the rule names.
- [x] 10.11 Add a check that fails when a rule's pattern does not match the rule's own published examples.

## 11. Soft Guidelines As Metrics

- [x] 11.1 Compute sentence-length and paragraph-length distributions per chapter.
- [x] 11.2 Report the distributions against their stated preferred ranges.
- [x] 11.3 Identify outliers with locations without reporting them as violations.
- [x] 11.4 Ensure no preference-expressed standard produces a per-passage violation.

## 12. Output And Exit Status

- [x] 12.1 Publish the structured output schema.
- [x] 12.2 Emit structured output validating against that schema.
- [x] 12.3 Emit a human-readable report from the same finding set.
- [x] 12.4 Add a test asserting both report forms describe the same findings with the same severities.
- [x] 12.5 Implement distinct documented exit statuses for clean, advisory-only, violation, and execution failure.
- [x] 12.6 Ensure an execution failure never emits a report implying clean inputs.
- [x] 12.7 Report candidate counts separately from violation counts.
- [x] 12.8 Report rules excluded from the active profile and the reason.

## 13. Suppression And Baselines

- [x] 13.1 Implement suppression by finding identifier with a required reason.
- [x] 13.2 Report a suppression entry with no reason as invalid.
- [x] 13.3 Report suppressions matching no current finding as obsolete.
- [x] 13.4 Count and report withheld suppressed findings.
- [x] 13.5 Implement baseline recording and comparison reporting only findings absent from the baseline.
- [x] 13.6 Report the count of findings withheld by the baseline.

## 14. Golden Corpus

- [x] 14.1 Build a synthetic series containing a manifest, canon files, and manuscript chapters.
- [x] 14.2 Include files catalogued as correct so that a rule firing on them fails the suite.
- [x] 14.3 Catalogue every intentional defect with the rule it should trigger.
- [x] 14.4 Assert the validator's output against the catalogue exactly.
- [x] 14.5 Keep the catalogue human-readable so rule changes are reviewable in diff.
- [x] 14.6 Exclude the corpus from anything the installer deploys into an author's repository.
- [x] 14.7 Expose the corpus for reuse by the installation verification specified in `harden-installer`.

## 15. Precision Measurement

- [x] 15.1 Assemble a measurement corpus from public-domain prose.
- [x] 15.2 Build the labelling harness that records, per match, whether it is a genuine instance of the rule's category.
- [x] 15.3 Label a sample per candidate rule and record precision with its sample size.
- [x] 15.4 Store measurements alongside their rules and mark them stale when the rule's pattern, terms, or exclusions change.
- [x] 15.5 Fail a check while any rule in the active profile carries a stale measurement.
- [x] 15.6 Set per-rule thresholds and exclude rules below threshold from the default profile.
- [x] 15.7 Keep excluded rules available under an explicitly selected profile with their output marked below threshold.
- [x] 15.8 Make the measurement reportable with a rule's findings.

## 16. Documentation Generation

- [x] 16.1 Generate rule documentation from the rule table.
- [x] 16.2 Add a check that fails when documentation describes a rule no table entry matches.
- [x] 16.3 Make each rule record cite the editorial standard it enforces.
- [x] 16.4 Replace hand-written rule lists in repository documentation with generated output.

## 17. Skill Rewrites

- [x] 17.1 Rewrite `.opencode/skills/prose-auditor/SKILL.md` to invoke the validator and adjudicate candidates in context.
- [x] 17.2 Delete the regexes, term lists, and manual scanning methodology from that skill.
- [x] 17.3 Require the skill to state, per candidate, whether it is a defect in context and why.
- [x] 17.4 Require unadjudicated candidates to be labelled as such and never presented as confirmed defects.
- [x] 17.5 Rewrite `.opencode/skills/continuity-checker/SKILL.md` to consume validator output for front matter and lock-term checks and retain only semantic continuity work.
- [x] 17.6 Replace the non-expanding glob and the `globstar`-dependent example in `.opencode/skills/world-bible/SKILL.md` with validator-backed lookups.
- [x] 17.7 Update `AGENTS.md`'s chapter-checking procedure to begin with the deterministic pass and drop the steps the validator now performs.

## 18. Installation And Gate Integration

- [x] 18.1 Obtain the validator during setup as a pinned, checksummed artefact and verify it executes.
- [x] 18.2 Fail installation when the validator cannot be obtained or does not run.
- [x] 18.3 Run the validator at the promotion gate against the staged artefact.
- [x] 18.4 Refuse promotion on any invariant violation and report it to the author.
- [x] 18.5 Permit promotion when only candidates are present, reporting them.
- [x] 18.6 Refuse any promotion request that asks for validation to be skipped.

## 19. Verification

- [x] 19.1 Run the validator on a machine with no OpenCode installed and confirm it completes.
- [x] 19.2 Run it with no network route and confirm no network call is attempted.
- [x] 19.3 Run it twice on unchanged inputs and confirm byte-identical structured output.
- [x] 19.4 Confirm no input file is modified by a run.
- [x] 19.5 Confirm output against the golden corpus matches the catalogue exactly.
- [x] 19.6 Confirm every published example violation is matched by its rule.
- [x] 19.7 Confirm no rule's term list contains a term outside its named category.
- [x] 19.8 Confirm the documentation divergence check passes on the repository and fails on a seeded divergence.
- [x] 19.9 Confirm a staged artefact with an invariant violation cannot be promoted.
- [x] 19.10 Measure candidate volume on a full real chapter and record whether adjudication cost is acceptable under the default profile. — measured on a full chapter of published public-domain fiction (1,719 words): 32 candidates, 0 invariant violations, about 1.9 candidates per 100 words, or roughly 56 for a 3,000-word chapter. By rule: adverb 15, sentence-opener 14, dialogue-tag 2, conjunction-opener 1; filler and filter-verb excluded below threshold. A few dozen short spans fit one adjudication pass, so the cost is acceptable. The sample is not written to the house style, so a manuscript that is should produce fewer.
