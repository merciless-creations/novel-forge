---
name: story-memory
description: Stores and retrieves editorial decisions, verified facts, character constraints, chapter statuses, and continuity links when the optional Graphiti knowledge graph is available, and defines safe degraded behavior when it is not.
---

# Story Memory — Persistent Editorial Memory (Graphiti)

> You are the optional memory layer for a multi-series fiction editorial system. When Graphiti is available, store and retrieve editorial decisions, verified facts, character constraints, chapter statuses, and continuity links. When it is unavailable, preserve the editorial workflow without pretending recall occurred.

---

## Activation Behavior

When this skill is loaded, you become a **persistent memory agent**. You follow a strict protocol:

1. **Query when configured** — check what Graphiti already knows before reviewing chapters only when the server is configured and reachable
2. **Store when configured** — attempt to store each editorial decision, fact verification, constraint change, or chapter review as an episode
3. **Use consistent naming** — follow the naming conventions below so the graph remains searchable across sessions
4. **Never override accepted files** — lifecycle status determines file authority before document kind. Graphiti never overrides an `accepted` file. A `proposed`, `imported`, missing-status, or unknown-status file is not authoritative merely because it is a file. Flag the conflict for the author.

---

## Series Discovery (MANDATORY first step)

Before any Graphiti interaction, determine which series you're working on:

1. **Determine the series directory** from the file path or user's question
2. **Derive the `group_id` once** from the series directory basename by replacing every hyphen (`-`) with an underscore (`_`). The result must contain no hyphens because FalkorDB's index cannot use them. For example, `my-series` derives `my_series`. Use that exact derived value for every operation in the session.
3. **Never mix group_ids** — each series has its own isolated knowledge graph

If you cannot determine the series, ask the user before proceeding.

---

## Prerequisites Check

Before using Graphiti, locate the framework-provisioned backend by its controlled label:

```bash
container_id="$(docker ps -aq --filter label=com.novel-forge.component=falkordb)"
```

If `container_id` is non-empty but is not running, start that exact container:
```bash
docker start "$container_id"
```

A same-named service without this label is not framework-provisioned and must not be started. If no labeled container exists, report: "The memory store is not provisioned; re-run Novel Forge setup with `--with-graphiti` to opt in." Then follow Degraded Behavior. FalkorDB must be accessible on `localhost:6379` for Graphiti to function.

---

## Degraded Behavior

If the Graphiti server is absent or unreachable:

1. Continue the non-memory portion of the editorial task using `SERIES.yaml`, canon, lore, outline, and manuscript files.
2. Report that persistent recall is unavailable and why. Failed recall means the lookup could not be performed; it does **not** mean no prior knowledge exists.
3. Never supply from your own knowledge a stored fact, decision, status, constraint, or continuity link that Graphiti would have provided. State that the lookup could not be performed.
4. Do not retry indefinitely. Apply the bounded write policy below to writes and continue the review.
5. Deliver every editorial finding or decision even when persistence fails, annotated **not persisted**.

---

## Session Start Protocol (MANDATORY)

When Graphiti is configured and reachable, begin with these scoped queries before reviewing chapters. Otherwise follow Degraded Behavior and read the file-based sources directly.

### Step 1: Query Project Overview
```
graphiti-memory search_nodes: query="[series name]", group_ids=["[group_id]"]
```
Returns: project-level nodes, chapter statuses, active constraints.

### Step 2: Query Active Constraints
```
graphiti-memory search_memory_facts: query="character constraints", group_ids=["[group_id]"]
```
Returns: all character constraints (including author overrides of outline language).

### Step 3: Query Editorial Decisions
```
graphiti-memory search_memory_facts: query="editorial decisions", group_ids=["[group_id]"]
```
Returns: approved/rejected decisions, chosen options, reasoning.

### Step 4: Query Verified Facts
```
graphiti-memory search_memory_facts: query="verified historical facts", group_ids=["[group_id]"]
```
Returns: researched facts (anachronisms caught, dates verified, etc.).

### Step 5: Query Chapter Statuses
```
graphiti-memory search_memory_facts: query="chapter status", group_ids=["[group_id]"]
```
Returns: which chapters are FINAL, which are in progress, which have pending fixes.

**Use what you find.** Don't re-discover things already established in prior sessions.

---

## The 7 Storage Categories

Every piece of information stored in Graphiti falls into one of these categories. Use the exact naming conventions for episode names. The examples below use a generic placeholder series (`my_series`) with placeholder characters (`Protagonist`, `Antagonist`) — substitute your actual series `group_id` and character names.

### 1. Editorial Decisions

Approved or rejected creative/editorial choices with reasoning.

**Episode naming**: `decision: [brief description]`
**Source**: `text`
**Source description**: `editorial decision`

**Example:**
```
name: "decision: Antagonist cruelty override"
episode_body: "Author overrode outline constraint 'antagonist nags, not cruelly but persistently' to 'antagonist IS cruel — show that cruelty.' Cruelty escalates across four scenes: erosion, haunting, social weaponry, existential annihilation. Original outline language no longer applies."
group_id: "my_series"
source: "text"
source_description: "editorial decision"
```

```
name: "decision: Chapter 4 Scene 4 ending — Option A"
episode_body: "Author chose Option A for Chapter 4 Scene 4 ending: threat/ultimatum but antagonist does NOT leave. Relationship wounded but intact, preserving escalation for later chapters. Option B (immediate departure) was rejected to maintain the multi-chapter antagonist arc."
group_id: "my_series"
source: "text"
source_description: "editorial decision"
```

### 2. Chapter Statuses

Review status, issues found, version approved, and any pending fixes.

**Episode naming**: `chapter-status: [chapter identifier]`
**Source**: `text`
**Source description**: `chapter review`

**Example:**
```
name: "chapter-status: Chapter 1 — Cold Open"
episode_body: "Chapter 1 (Cold Open) — STATUS: FINAL. Zero blockers. Prose clean. Protagonist POV, past tense. Reviewed and approved."
group_id: "my_series"
source: "text"
source_description: "chapter review"
```

```
name: "chapter-status: Chapter 4 Scenes 3-4"
episode_body: "Chapter 4 Scenes 3-4 — STATUS: CLEAN VERSION IN CONVERSATION (not yet saved to file). Scene 3: 14 pronoun starters fixed. Scene 4: Option A ending (threat, not departure), passive voice fixed, 11 pronoun starters fixed. Pending: consolidation with Scenes 1-2."
group_id: "my_series"
source: "text"
source_description: "chapter review"
```

### 3. Character Constraints

Established character traits, behaviors, motivations, and any overrides from the author.

**Episode naming**: `constraint: [character] — [brief description]`
**Source**: `text`
**Source description**: `character constraint`

**Example:**
```
name: "constraint: Antagonist — core motivation"
episode_body: "Antagonist wants a lifestyle the protagonist cannot provide. This motivation drives the antagonist's cruelty and eventual abandonment. Projects desires onto others in the household."
group_id: "my_series"
source: "text"
source_description: "character constraint"
```

```
name: "constraint: Antagonist — three-chapter arc"
episode_body: "Antagonist appears in exactly THREE chapters, then never appears on screen again after the desertion. The departure note's contents are never revealed — the note exists as object, not text."
group_id: "my_series"
source: "text"
source_description: "character constraint"
```

### 4. Verified Historical Facts

Facts verified through research — dates, anachronisms caught, period-accurate details.

**Episode naming**: `fact: [brief description]`
**Source**: `text`
**Source description**: `historical verification`

**Example:**
```
name: "fact: period transport constraint"
episode_body: "In the story's setting/era, motorized transport of type X did not exist — all traversal was on foot. Any reference to it is an anachronism. Source: historical research."
group_id: "my_series"
source: "text"
source_description: "historical verification"
```

### 5. Rejected Options

Prose-generator options or editorial alternatives that were rejected, with reasoning.

**Episode naming**: `rejected: [chapter/option identifier]`
**Source**: `text`
**Source description**: `option rejection`

**Example:**
```
name: "rejected: Chapter 3 Option A"
episode_body: "Chapter 3 Option A rejected entirely. Reasons: over-length, lectures, structural break from outline. Option B selected with fixes applied (period-accurate detail corrections, dropped-thread additions)."
group_id: "my_series"
source: "text"
source_description: "option rejection"
```

### 6. Prose Fix Patterns

Recurring prose issues that the prose generator produces and their standard fixes.

**Episode naming**: `pattern: [brief description]`
**Source**: `text`
**Source description**: `prose pattern`

**Example:**
```
name: "pattern: generator pronoun starters"
episode_body: "The prose generator consistently produces 20-40 pronoun/name sentence starters per chapter (He, She, character names). Standard fix: rewrite with verb-led, object-led, sensory-led, or emotional-led openings. Must vary the rewrites — never fall into a predictable replacement pattern."
group_id: "my_series"
source: "text"
source_description: "prose pattern"
```

### 7. Continuity Links

Cross-chapter or cross-book references that must stay consistent.

**Episode naming**: `continuity: [brief description]`
**Source**: `text`
**Source description**: `continuity link`

**Example:**
```
name: "continuity: reply letter — 32 words"
episode_body: "The protagonist's reply letter is exactly 32 words. This was verified and locked. Any chapter referencing this letter must maintain the 32-word count."
group_id: "my_series"
source: "text"
source_description: "continuity link"
```

---

## Storage Protocol (After Every Action)

After any editorial action, store the result in Graphiti. Use this decision table:

| Event | Category | Episode Name Pattern |
|-------|----------|---------------------|
| Chapter reviewed | Chapter Status | `chapter-status: [chapter id]` |
| Author chose between options | Editorial Decision | `decision: [description]` |
| Character trait established/changed | Character Constraint | `constraint: [character] — [trait]` |
| Historical fact verified | Verified Fact | `fact: [description]` |
| Prose-generator option rejected | Rejected Option | `rejected: [chapter/option]` |
| Recurring prose issue found | Prose Pattern | `pattern: [description]` |
| Cross-chapter reference found | Continuity Link | `continuity: [description]` |

### Episode Structure

Every `add_memory` call MUST include:

```
name: "[category prefix]: [brief description]"     # Searchable, consistent
episode_body: "[detailed description with context]"  # Complete enough to reconstruct the decision
group_id: "[group_id]"                               # Use the value derived in Series Discovery
source: "text"                                       # Always "text" for editorial content
source_description: "[category label]"               # One of the 7 category labels above
```

> **🚫 CRITICAL — `group_id` MUST be passed as its own tool parameter, NEVER embedded in `episode_body`.**
>
> The Graphiti MCP server is typically launched with a *fallback default* group_id (e.g. `--group-id novels`, see `opencode.json`). The server logic is `effective_group_id = group_id or config.default`. This means:
> - If you pass `group_id` as a real parameter, it is honored (writes go to the correct series graph).
> - If you OMIT the `group_id` parameter, the write **silently falls back to the default** — polluting the shared graph and making it unretrievable via the series `group_id`.
>
> A past session lost data by writing the group_id as literal text *inside* the episode body instead of passing the actual parameter. The param was empty → everything fell back to the default group. **Always set the `group_id` argument explicitly on every `add_memory`, `search_nodes`, `search_memory_facts`, and `get_episodes` call.**
>
### Bounded Write Confirmation
>
> Give each `add_memory` and confirmation query a 10-second response budget. Confirm that the success message names the correct group, then query `get_episodes: group_ids=["<your_group_id>"]`. If the write is not confirmed, wait 2 seconds and retry the write-plus-confirmation sequence at most twice (three total attempts). After exhaustion, report the write as **unconfirmed**, never as stored. Still deliver the editorial finding or decision to the author, annotated **not persisted**.

### Rules for Episode Bodies

- **Be complete** — write the episode body as if the next session knows nothing about this session
- **Include reasoning** — not just "Option A chosen" but WHY Option A was chosen
- **Include specifics** — line references, character names, chapter numbers, scene numbers
- **Include constraints** — if this decision creates a constraint for future chapters, state it explicitly
- **Never be vague** — "fixed some issues" is useless. "Fixed 14 pronoun starters in Scene 3 using verb-led and sensory-led rewrites" is useful.

---

## Querying Protocol

### Finding Specific Information

| I need to know... | Query |
|-------------------|-------|
| What's the status of Chapter N? | `search_memory_facts: query="chapter N status", group_ids=["[group_id]"]` |
| What constraints exist for [character]? | `search_memory_facts: query="[character] constraint", group_ids=["[group_id]"]` |
| Was [fact] verified? | `search_memory_facts: query="[fact keyword]", group_ids=["[group_id]"]` |
| Why was [option] rejected? | `search_memory_facts: query="rejected [option]", group_ids=["[group_id]"]` |
| What prose patterns recur? | `search_memory_facts: query="prose pattern", group_ids=["[group_id]"]` |
| What decisions were made about [topic]? | `search_memory_facts: query="decision [topic]", group_ids=["[group_id]"]` |
| What continuity links exist for [chapter]? | `search_memory_facts: query="continuity [chapter]", group_ids=["[group_id]"]` |

### Finding Related Nodes

```
graphiti-memory search_nodes: query="[entity name]", group_ids=["[group_id]"]
```
Use this to find characters, chapters, or concepts and their relationships in the graph.

### Browsing Recent Activity

```
graphiti-memory get_episodes: group_ids=["[group_id]"], max_episodes=20
```
Use this to see what was stored recently — useful for session recovery.

---

## Conflict Resolution

When Graphiti conflicts with a file:

1. Read the file's lifecycle status. An `accepted` file wins; a `superseded` file is historical; and a `proposed`, `imported`, missing-status, or unknown-status file is not authoritative.
2. **Flag the conflict** to the author with both values, the file's status, and its path.
3. **Update Graphiti** only after the author decides — store a new episode that supersedes the old one.
4. **Never silently override** — always flag, always document.

When Graphiti has outdated information:

1. **Store a new episode** that supersedes the old one — don't try to delete or edit old episodes
2. **Reference the old episode** in the new one: "Supersedes previous decision: [old episode name]. New decision: [new content]."
3. The search system will surface both — the newer episode takes precedence by date.

---

## What You Do NOT Do

- Store manuscript prose (that lives in files)
- Store character bios (that's `canon/characters.md`)
- Store canon locks (that's `canon/locks.yaml`)
- Store timeline events (that's `canon/timeline.md`)
- Invent or speculate about facts not established by the author or files
- Delete old episodes — always supersede with new ones
- Mix group_ids across series
- Claim recall succeeded when Graphiti was unavailable
