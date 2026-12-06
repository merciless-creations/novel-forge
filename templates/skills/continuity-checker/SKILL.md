---
name: continuity-checker
description: Runs deterministic manuscript validation, then checks semantic continuity against authoritative series canon, timelines, lore, outlines, and prior chapters. Use for factual inconsistencies, character contradictions, and context-dependent canon questions. Not for prose quality or pacing.
---

# Continuity Checker — Semantic Continuity Review

The validator owns structural, front-matter, sequencing, and exact canon-term detection. This skill consumes its report and performs only the semantic continuity work that requires narrative context.

## Required Workflow

1. Determine the series directory from the target path and read its `SERIES.yaml`.
2. Run the deterministic pass first:
   ```bash
   novel-forge-validator --format json "<chapter-book-or-series-path>"
   ```
3. Read the structured output before doing semantic review:
   - use validator findings for manifest, file, front-matter, sequence, word-count, and canon-term checks;
   - do not repeat those checks manually;
   - preserve candidate status for every `kind: candidate` item until contextual adjudication;
   - route prose candidates to `prose-auditor`, or label them **unadjudicated candidate** if they must appear in this report.
4. Load the manifest-declared canon, lore, timeline, outline, and relevant manuscript sources.
5. Apply the source-of-truth hierarchy below and review only semantic continuity.
6. Record confirmed findings under `<series-dir>/.forge/staging/findings/`. Never edit the target file.

The validator's advisory-only exit status means the run completed with candidates. An execution failure or invalid report is a blocker to this workflow; do not replace it with manual structural or lock-term scanning.

## Canon Sources — Status Before Kind

Apply the status-based hierarchy in root `AGENTS.md`:

1. An `accepted` document outranks every `proposed` or `imported` document, regardless of path or kind.
2. A missing or unknown status is treated as `imported` and is not authoritative.
3. A `superseded` document is historical; never consult it for current truth or report conflicts against it.
4. Within the same status tier, use kind precedence: manuscript, master outline, lore document, canon file.

Thus an accepted canon lock outranks an imported manuscript, while an accepted manuscript outranks an accepted canon file. Root `AGENTS.md` and `AI Prompt.md` provide editorial rules, not story facts. If current authoritative sources conflict, report the conflict to the author rather than resolving it yourself.

## Semantic Continuity Review

For the target chapter and every character, event, place, object, or system it uses, determine whether context agrees with authoritative sources:

### Character continuity

- actions, knowledge, dialogue, motivations, and relationships remain consistent;
- physical description and identity remain consistent;
- presence, location, and life state are possible at this point in the timeline.

### Timeline and causality

- events follow established chronology and prior chapter state;
- dates, elapsed time, travel, and era-specific details are coherent;
- references to earlier events describe what authoritative sources establish.

### Outline and plot continuity

- the chapter covers the relevant outline commitments;
- plot threads are neither silently dropped nor contradicted;
- additions absent from the outline are reported as review notes, not automatic defects.

### World and POV continuity

- technology, geography, organizations, and systems agree with lore;
- the active viewpoint does not know or perceive information unavailable to that character;
- scene-level viewpoint remains internally consistent.

These are meaning-dependent judgements. Quote the manuscript passage and the authoritative source passage that establish each finding. If the evidence is incomplete, report **unable to verify against canon sources**, not a confirmed contradiction.

## Validator Candidate Handling

When this skill adjudicates a validator candidate, state one verdict and a reason:

- **defect in context**;
- **acceptable in context**;
- **unadjudicated candidate**.

Never restate a candidate as a violation without context. Never rescan the manuscript using a copied pattern or term list. The tool finds candidates; the model decides what they mean in the chapter.

## Finding Records

Every issue is a proposal, never an edit. Persist one JSON record per confirmed issue under `<series-dir>/.forge/staging/findings/` using the finding-record schema from `lib/findings.sh`:

```json
{
  "schema": 1,
  "identifier": "sha256 of target path, rule identifier, and whitespace-normalised observed text",
  "rule_identifier": "validator rule or semantic continuity identifier",
  "severity": "blocker | warning | note",
  "target_path": "repository-relative path",
  "location": "line or range reference",
  "observed_text": "exact text that triggered the finding",
  "proposed_replacement": "optional replacement; omit when no deterministic fix exists",
  "canon_source": "accepted source path and fact or lock reference",
  "status": "open"
}
```

Identifiers must not include a line number. Preserve a validator identifier when mapping its finding into staging. Use lowercase severity values. Do not create a confirmed finding record for an acceptable or unadjudicated candidate.

## Severity

- **BLOCKER:** authoritative factual contradiction or impossible continuity state.
- **WARNING:** evidence-backed inconsistency that remains ambiguous.
- **NOTE:** non-blocking continuity observation or outline deviation.

Report the target location, observed text, authoritative source, and reasoning for every item. Keep validator violations, semantic findings, and unadjudicated candidates separately counted.

## Boundaries

- Do not generate or rewrite prose.
- Do not assess prose quality or pacing.
- Do not invent lore, names, facts, or missing causal links.
- Do not make creative decisions for the author.
- Do not assume an unverifiable claim is correct.
- Do not edit a target file to resolve a finding.
