## Why

Roughly forty of the framework's editorial rules are mechanically decidable — file naming, front matter shape, required fields, declared word count versus actual, enum values, chapter sequencing, duplicate detection, exact forbidden phrases, exact canon spellings — and every one of them is implemented as English prose for a language model to apply by reading. Nothing executes. Nothing has a measured false-positive rate. Nothing fails when the rules and the manuscripts disagree.

The rules show the cost of that arrangement. `prose-auditor:168` offers `\bwas\s+\w+ed\b` as the passive-voice pattern, which cannot match `was written`, `was seen`, `was taken`, or `was given` — four of the six examples the same skill lists at `:132` as canonical violations. `prose-auditor:100` includes `could` and `known` in the sensory-filter-verb list, where they are not sensory verbs and `could` is a modal that appears in ordinary narration. The cliché list at `:128-136` contains `the center of`, `the color of`, and `stared at the`, which are neutral constructions rather than worn-out phrases. `world-bible:134` shows `grep -i "term" "<dir>/lore/*.md"`, where the quotes prevent the glob from ever expanding, and `:137` uses `**` without `globstar`. None of these are caught, because nothing runs them.

The arrangement is also expensive and slow. A missing front matter field currently costs a full-chapter model call to discover, and the answer varies between runs. Deterministic checks are free, instant, reproducible, and testable — and running them first leaves the model to do the part only it can do.

There is a second reason to build this outside the agent. Every other change in this set describes behaviour that must be verified, and verification of an LLM pipeline against prose instructions is not verification. A standalone, tested binary that works with no agent, no MCP server, and no network gives the rest of the system something real to stand on: `harden-installer` can prove a fresh install can actually find defects, `add-canon-promotion-boundary` can enforce invariants at the promotion gate rather than trusting the agent that proposed the change, and CI can fail on a regression in the rules themselves.

## What Changes

- Add a standalone manuscript validator that runs without OpenCode, without any MCP server, and without network access.
- Split checks into two kinds with different contracts: **invariants**, which are decidable and reported as violations, and **candidates**, which are pattern matches the model must adjudicate in context.
- Enforce invariants: file naming, front matter schema and required fields, enum values, chapter number agreement between filename and front matter, chapter sequence gaps and duplicates, declared-versus-actual word count, YAML well-formedness, `SERIES.yaml` manifest integrity, and exact-match canon term spellings.
- Emit candidates with location and quoted context, never as verdicts: sentence openers, `-ly` adverbs, filter verbs, dialogue tags, filler words, cliché phrases, passive constructions, and sentence and paragraph length metrics.
- Give every finding a stable identifier derived from rule, path, and content, so findings survive edits elsewhere in the file and can be suppressed, baselined, and diffed between runs.
- Correct the defective patterns the skills currently publish, including irregular past participles for passive detection and the mis-classified filter verbs and clichés.
- Ship a golden fixture corpus — a synthetic series with known, catalogued defects — and assert exact expected output against it.
- Measure and publish a false-positive rate per candidate rule, and gate any rule that exceeds its threshold out of the default profile.
- Emit machine-readable output for the agent and the promotion gate, and human-readable output for the author.
- Replace the executable portions of `prose-auditor` and `continuity-checker` with invocations of the validator, leaving those skills to adjudicate candidates and judge semantics.

## Capabilities

### New Capabilities

- `manuscript-validation`: Deterministic, standalone validation of manuscript and canon files against decidable invariants — naming, schema, required fields, enums, sequencing, word counts, manifest integrity, and exact canon term matching — with stable finding identifiers and machine-readable output.
- `prose-candidate-detection`: Deterministic detection of prose-rule candidates for model adjudication, with explicitly bounded claims, measured false-positive rates, corrected patterns, and a profile mechanism that excludes rules failing their accuracy threshold.

### Modified Capabilities

<!-- None. The findings format specified by `add-canon-promotion-boundary` is satisfied as written; no requirement there changes. -->

## Impact

- New top-level source tree for the validator, with its own test suite and fixture corpus. This is the repository's first executable code beyond shell scripts, and the language choice is a design decision recorded in `design.md`.
- `.opencode/skills/prose-auditor/SKILL.md` — the nine rule categories, their regexes, and the manual scanning methodology are replaced by invocation of the validator plus adjudication guidance for candidates.
- `.opencode/skills/continuity-checker/SKILL.md` — front matter and lock-term checks are replaced by validator invocation; semantic continuity checking remains.
- `.opencode/skills/world-bible/SKILL.md` — the broken glob and `globstar` examples are replaced by validator-backed lookups.
- `AGENTS.md` — the "How to Check a Chapter" procedure gains a deterministic first step and loses the steps the validator now performs.
- `setup.sh` — must install the validator binary or runtime and verify it executes.
- `harden-installer` — its review-capability fixture and the validator's golden corpus are the same artefact and must be built once.
- `add-canon-promotion-boundary` — the promotion gate runs the validator against the staged artefact and refuses promotion on an invariant violation, which the agent cannot bypass.
- Rules currently stated only in prose become stated in two places: the validator's rule definitions and the skill documentation. The design must make the validator the single source and the documentation generated or checked against it.
