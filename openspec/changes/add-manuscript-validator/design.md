# Design — Manuscript Validator

## Context

The framework's editorial rules exist as prose instructions for a language model. Some of those rules are genuinely questions of judgement; most are not. A chapter number that disagrees with its filename, a front matter field that is absent, a declared word count that no longer matches the body, a canon name spelled two ways — these have answers, and asking a model for them costs money, takes seconds, and returns a different answer on a different day.

The prose rules show what happens when a mechanical rule is written as prose and never executed. The passive-voice pattern published at `prose-auditor:168` cannot match four of the six passive examples the same file lists at `:132`. The filter-verb list at `:100` includes a modal. The worn-phrase list at `:128` includes three neutral grammatical fragments. These are not subtle errors; they are the errors you get when nothing runs.

There is a second motivation that matters more than cost. Every other change in this set specifies behaviour that must be verified, and an LLM pipeline checked by prose instructions cannot verify anything. A tested binary that runs with no agent gives the rest of the system a foundation: installation can prove a fresh machine can actually detect defects, the promotion gate can enforce invariants without trusting the agent that proposed the change, and a regression in the rules fails CI instead of quietly degrading reviews.

The boundary this change draws is the one that matters: code decides what is decidable and produces candidates for what is not. It does not pretend that a dead character's name appearing in chapter twelve means a resurrection rather than a memory, a quotation, a dream, or a flashback. That remains the model's work, and the tool's job is to find the sentence and hand it over.

## Goals / Non-Goals

**Goals:**

- One tested implementation of every decidable rule, runnable with no agent, no server, and no network.
- A clear and enforced distinction between what the tool asserts and what it merely surfaces.
- Correct patterns, with each rule's claim written down and its accuracy measured rather than assumed.
- Stable finding identity, so review can be incremental and findings can be suppressed without suppressing something else.
- A single source for rule definitions, so documentation cannot drift from behaviour.
- A fixture corpus that makes rule changes visible in a diff.

**Non-Goals:**

- Judging prose quality, pacing, or story structure. That boundary is already drawn and this change does not move it.
- Semantic continuity. Character behaviour, causality, anachronism, and head-hopping stay with the model.
- Natural-language understanding. No parser, no coreference, no entity resolution. The rules here are lexical, structural, and arithmetic.
- Rewriting prose or proposing replacements for candidates.
- A general-purpose prose linter for anyone else's house style. This implements one project's standards.

## Decisions

### A single compiled binary, not a script in a provisioned runtime

The tool is distributed as one statically linked executable per platform. It has no interpreter to install, no dependency resolution at install time, and no virtual environment to go stale.

The alternative was a script in a runtime the installer already provisions, but the installer does not reliably provision one. The Python toolchain exists only to serve an MCP server that `trim-mcp-provisioning` makes optional, and macOS does not ship a usable Python by default. Node is present only because OpenCode is, and OpenCode distributes as a standalone binary rather than as a package in a shared runtime. Making the validator depend on a runtime would mean provisioning that runtime for every install, which is exactly the kind of incidental dependency the installer changes are removing.

Go is the implementation language: it cross-compiles to the four target platforms without a toolchain per target, starts fast enough to be invoked per file, embeds its rule definitions and lexicons in the binary, and its regular expression engine has no catastrophic backtracking, which matters for patterns applied to arbitrary author text.

**Rejected**: writing it in TypeScript so a future OpenCode plugin could import it directly. The plugin is a thin adapter either way, and a subprocess boundary has a real advantage — the plugin cannot drift from the CLI, because it is the CLI.

### Candidate rules are data; invariant checks are code

Invariants need arithmetic, directory traversal, and cross-file reasoning, so they are implemented as code. Candidate rules are pattern matches with scope, exclusions, a claim, and a threshold, so they are declarative entries embedded in the binary. Both register into one rule table.

That table is the source from which documentation is produced. A rule described in a skill file that no table entry matches is a divergence and fails a check. This is the structural fix for the current situation, where the same rule is stated in `AI Prompt.md`, in `AGENTS.md`, and in `prose-auditor`, with the three disagreeing and nothing noticing.

### Precision measures detection, not desirability

A candidate rule's measured precision answers one question: of the matches this rule produced, how many are genuine instances of the category the rule names? Whether the author should change any of them is a different question, and it is not the tool's to answer.

This resolves what otherwise looks like an impossible measurement problem. The framework repository contains no manuscripts, and the author's are private, so there is no in-repo corpus of the right kind of prose. Public-domain fiction is real prose, redistributable, and available in quantity — and it is perfectly serviceable for this metric, because asking whether `was written` is a passive construction does not depend on whether the sentence is any good. That the measurement corpus is full of prose the house style would reject is irrelevant to precision and would only have mattered if the metric were about desirability.

**Consequence worth stating plainly**: nothing here measures whether a rule is worth having. A rule can detect its category with perfect precision and still waste the author's attention every time it fires. That judgement stays with the author, informed by use.

### Finding identity is content-derived, with a bounded failure mode

An identifier is derived from the rule, the path relative to the series root, the normalised matched text, and a normalised window of surrounding context. Line numbers are deliberately excluded, because an insertion at the top of a chapter would otherwise invalidate every suppression below it.

Two identical matches with identical surroundings in one file collide, so they are disambiguated by ordinal. The failure mode is specific and small: correcting the earlier of two exactly identical occurrences renumbers the later one, and a suppression attached to it is reported as obsolete rather than silently moved. That is the correct behaviour for an ambiguous case — it surfaces rather than guesses.

### Sentence segmentation is a named component with its own fixtures

Most prose rules are scoped to a sentence or to a sentence's opening, so segmentation sits underneath them. Splitting on terminal punctuation fails on abbreviations, initials, ellipses, decimal numbers, and dialogue whose closing punctuation precedes the quotation mark — which is to say it fails constantly on fiction.

The segmenter is therefore a distinct component with its own fixture set of hard cases, and every sentence-scoped rule records that its accuracy is bounded by the segmenter's. A rule cannot claim precision its segmenter cannot support.

### Candidates enter the findings format at the lowest severity

The promotion boundary already specifies a findings format with a severity. Candidates have no severity of their own, because an unadjudicated match is not yet a defect. They therefore enter that format at the advisory level, and adjudication by the model may raise it. Invariant violations carry the severity their rule declares.

This keeps one findings format across the system rather than two.

### The skills lose their patterns entirely

When `prose-auditor` is rewritten to consume validator output, the regexes and term lists are deleted from it rather than left as reference. A model given both a tool and a copy of the tool's patterns will sometimes use the patterns, and then the two implementations drift. Removing them leaves nothing to drift.

What remains in the skill is the part that was always the model's: deciding whether a flagged construction is a defect here, in this sentence, in this chapter.

### The golden corpus is one artefact, shared

The synthetic series with catalogued defects serves the validator's test suite and the installation verification specified in `harden-installer`. Building two fixture corpora for the same purpose would guarantee they diverge. The corpus lives in the framework repository's test tree and is never deployed into an author's repository.

## Risks / Trade-offs

**A compiled language in a shell repository raises the contribution bar and adds a release process.** Today a contributor edits a markdown file; afterwards, changing a rule means building and testing a binary. This is the intended trade — rules that cannot be wrong without a test failing are worth the ceremony — but it is a real cost, and it means the installer must now obtain and verify a platform-specific artefact, which ties this change to the pinning and verification work in `harden-installer`.

**Deterministic detection on real prose produces a great many candidates.** A chapter of ordinary fiction will match the adverb, filter-verb, and sentence-opener rules dozens of times each. If the model must adjudicate every one, the review becomes slower and more expensive than it was, and the cost argument inverts. Mitigations are built into the spec — the default profile carries only rules that have earned their place, soft guidelines report as distributions rather than per-instance findings, and candidates arrive batched with context — but the honest position is that the candidate volume is an open empirical risk until it is measured on real chapters.

**Centralising rule definitions removes the author's ability to edit a rule by editing prose.** That ability is currently how the rules got into their present state, so losing it is mostly good, but the author is a novelist and the rules are their house style. The declarative rule table and series-level overrides have to be genuinely approachable, or this change will have traded a drifting system the author controls for a correct one they cannot adjust.

**Exact assertion against the golden corpus makes every rule change a fixture change.** The intended effect is that rule changes become visible and reviewable. The failure mode is a contributor regenerating the expected output wholesale to make the suite green. Keeping the catalogue human-readable and reviewing it in diff is the only defence, and it is a social one.

**Segmentation errors propagate silently into every sentence-scoped rule.** A missed boundary does not produce an error; it produces a wrong candidate or a missed one, attributed to the rule rather than the segmenter. The fixture set reduces this; it does not eliminate it.

## Migration Plan

1. Build the validator with invariant checks only, plus the golden corpus and its test suite. Ship it as a standalone CLI that changes nothing about how the framework currently behaves.
2. Run it in CI against the corpus and against the repository's own templates.
3. Implement the segmenter and its fixture set, then the candidate engine with corrected patterns, then the precision harness against public-domain prose. Publish the measurements and set the default profile from them.
4. Install the binary during setup and verify it executes, reusing the corpus for installation verification.
5. Rewrite `prose-auditor` and `continuity-checker` to invoke the validator and adjudicate its output, deleting their patterns and term lists.
6. Add the promotion-gate check so an invariant violation refuses promotion.
7. Generate rule documentation from the rule table and add the divergence check.

Steps 1 and 2 deliver value alone and can ship before anything else in this change. Step 5 should not ship before step 3, or the skills will lose their patterns before the validator has replacements. Step 6 depends on `add-canon-promotion-boundary`.

## Open Questions

- **Build from source at install time, or fetch a prebuilt release?** Fetching is faster and needs no toolchain on the author's machine, but it requires a release pipeline, checksummed artefacts, and ideally signatures. Building needs a compiler the installer would have to provision. Leaning toward fetching pinned, checksummed release artefacts, since the installer already fetches pinned external dependencies and will have the verification machinery.
- **Where do series-level rule overrides live, and how do they coexist with a single source of truth?** The series manifest already has an unused hook for a style override. Whether an override may add rules, or only disable and retune existing ones, decides whether the rule table remains authoritative.
- **Should the segmenter be written or adopted?** A well-tested segmentation library would start more accurate than anything written here, at the cost of a dependency and whatever its own failure modes are on dialogue-heavy fiction. The fixture set should be built first, so the choice can be made on measurements rather than on preference.
- **Is recall worth measuring?** Precision is measurable from the tool's own output. Recall requires an exhaustively labelled passage, which is expensive to produce and must be redone whenever a rule changes. A missed adverb costs little; a missed canon-spelling discrepancy costs more, which suggests measuring recall for invariants only, where the corpus is synthetic and already exhaustively labelled.
