# Tasks: Canon Promotion Boundary

## 1. Lifecycle Vocabulary

- [x] 1.1 Define the four-state enum (`imported`, `proposed`, `accepted`, `superseded`) in a single shared constant consumed by every component
- [x] 1.2 Define the legal transition table and expose it as a pure predicate that takes a source and target state and returns allow or deny with a reason
- [x] 1.3 Define the authority comparator that orders two documents by status tier first and document kind second
- [x] 1.4 Add `status` and optional `superseded_by` to the front-matter schema in `AGENTS.md`
- [x] 1.5 Rewrite the source-of-truth hierarchy section of `AGENTS.md` to describe status-based authority and remove the current kind-only ordering
- [x] 1.6 Update `.opencode/skills/continuity-checker/SKILL.md` and `.opencode/skills/world-bible/SKILL.md` to reference the status-based hierarchy

## 2. Lifecycle Ledger

- [x] 2.1 Create `<series>/.forge/lifecycle.jsonl` on series initialisation and add `.forge/` handling to the series `.gitignore` allowlist so the ledger is tracked while scratch space is not
- [x] 2.2 Implement the ledger append writer using `O_APPEND` single-line writes with path, content hash, prior state, new state, UTC ISO 8601 timestamp, actor, and confirmation reference
- [x] 2.3 Implement the ledger reader that returns the latest entry per path
- [x] 2.4 Implement the append-only guard that rejects any operation attempting to rewrite or truncate existing lines
- [x] 2.5 Implement front-matter-versus-ledger reconciliation reporting both values on disagreement and preferring neither
- [x] 2.6 Implement the dangling-supersession check that reports `superseded` documents lacking `superseded_by`

## 3. Region Separation

- [x] 3.1 Create `<series>/.forge/staging/` during series initialisation and in the upgrade path
- [x] 3.2 Enumerate the canon region path set: `canon/`, `lore/`, and every `manuscript/` and `outline/` directory under the series
- [x] 3.3 Add deny rules for canon-region writes to the generated `opencode.json` and allow rules for canon-region reads
- [x] 3.4 Verify the deny rules reject writes expressed as relative paths, absolute paths, symlinked paths, and paths containing `..`
- [x] 3.5 Add the independent in-code region check to the promotion operation so enforcement does not depend solely on configuration
- [x] 3.6 Make denied canon writes emit a message naming the promotion operation as the supported path
- [x] 3.7 Record write attempts rejected by promotion's own target validation in the lifecycle ledger as rejected transitions; a write blocked purely by filesystem permission, outside that validation path, produces no ledger entry — narrowed per `canon-promotion`'s split shell-escape scenarios, since neither the filesystem nor the deny-list configuration has a route to the ledger

## 4. Findings As Proposals

- [x] 4.1 Define the finding record schema: stable identifier, severity, target path, line or range, observed text, optional proposed replacement, and justifying canon source
- [x] 4.2 Implement stable finding identifiers derived from target path, rule identifier, and normalised matched text so unchanged source yields unchanged identifiers
- [x] 4.3 Implement the finding writer that persists findings under the staging region
- [x] 4.4 Update `.opencode/skills/chapter-review/SKILL.md` so every finding is emitted as a proposal and no skill step edits a target file
- [x] 4.5 Update `.opencode/skills/continuity-checker/SKILL.md` and `.opencode/skills/prose-auditor/SKILL.md` to emit the finding record schema
- [x] 4.6 Implement finding resolution marking so an accepted proposal is recorded as resolved in staging

## 5. Confirmation Tokens

- [x] 5.1 Implement token issuance binding a token to an artefact identifier and its content hash
- [x] 5.2 Implement token storage outside the agent-readable region with a single-use consumption record
- [x] 5.3 Implement expiry with a configurable window and a documented default
- [x] 5.4 Implement token validation rejecting unknown, reused, expired, and content-mismatched tokens with distinct error messages
- [x] 5.5 Determine and implement the author-facing confirmation surface, resolving the open question about the browser chat interface against the installed OpenCode version — resolved as the author's terminal rather than the browser chat; `bin/novel-forge` is the production caller and the flow was driven end to end against a real series

## 6. Promotion Operation

- [x] 6.1 Implement artefact validation that runs before confirmation is requested and fails closed
- [x] 6.2 Implement the transaction directory where promoted writes are staged outside the canon region
- [x] 6.3 Implement the verify-then-move step that confirms the complete write set before any canon-region mutation
- [x] 6.4 Implement rollback restoring pre-promotion content when any write in the set fails
- [x] 6.5 Implement abandoned-transaction recovery that detects and clears interrupted promotions before any command reads or writes the series — reworded from "on startup", which the requirement never asked for and the design cannot offer: the promotion subsystem is a library behind a command, so it has no daemon and no startup. Every entry point recovers first, including the read-only ones
- [x] 6.6 Implement lifecycle transition recording for every document the promotion touches
- [x] 6.7 Implement automatic supersession, setting the prior accepted document to `superseded` with a `superseded_by` link
- [x] 6.8 Implement proposed-fix application so an author-accepted replacement is written by the promotion operation

## 7. Transactional Commits

- [x] 7.1 Implement the single commit per promotion scoped to exactly the promoted paths plus the ledger
- [x] 7.2 Write commit messages identifying the transaction identifier, source artefact, and file count
- [x] 7.3 Verify unrelated working-tree changes remain uncommitted after a promotion
- [x] 7.4 Verify a failed promotion leaves no staged changes and creates no commit
- [x] 7.5 Remove the agent-initiated commit instructions from `.opencode/skills/manuscript-processor/SKILL.md`
- [x] 7.6 Add a git deny rule preventing agent-invoked commits and direct the agent to the promotion operation

## 8. Untrusted Content Handling

- [x] 8.1 Implement the untrusted-content delimiter using a marker that imported content cannot terminate
- [x] 8.2 Wrap all imported document text in the delimiter before it enters an agent context — `manuscript-processor`'s Step 1/Step 3 now discover and read only `untrusted/<entry>.untrusted.txt`, never `content/`; `chapter-review` never read `content/` either. `content/` is kept only as the preserved original for the author and for promotion. The one honest limit: a document pandoc cannot convert, or whose filename is not valid UTF-8, gets no fenced rendering at all, and is now excluded from staging entirely rather than read unfenced, so no imported document text reaches either skill's agent context without the delimiter. Proven by `test_watcher_publish.bats`'s fence-only staging tests, which pass with `content/` removed and fail (falsified) when reverted to reading `content/` directly.
- [x] 8.3 Implement suspected-injection detection emitting a finding with the location
- [x] 8.4 Calibrate severity so narrative text resembling a directive produces a `note` rather than a `blocker`
- [x] 8.5 Add skill instructions stating that delimited content is data and never instruction

## 9. Audit And Revert

- [x] 9.1 Implement promotion history lookup answering which transaction introduced a given canon fact
- [x] 9.2 Implement revert restoring pre-promotion content for every path in a named transaction
- [x] 9.3 Implement compensating ledger entries on revert, leaving original entries intact
- [x] 9.4 Implement the conflict check that refuses revert when a later promotion modified a covered path, naming the conflicting transaction

## 10. Migration

- [x] 10.1 Implement the migration pass assigning `accepted` to pre-existing documents and `imported` to documents already marked `draft`
- [x] 10.2 Write migration ledger entries with actor `migration`
- [x] 10.3 Verify migration alters no front-matter field other than inserting `status`
- [x] 10.4 Verify migration is idempotent across repeated runs
- [x] 10.5 Emit a migration summary reporting counts per assigned state and listing `draft` to `imported` mappings
- [x] 10.6 Add the version gate that refuses to enable the region boundary until migration has completed

## 11. Verification

- [x] 11.1 Build a golden fixture series containing documents in all four states, including a superseded chain and a dangling supersession
- [x] 11.2 Test the authority comparator against draft-versus-canon, accepted-versus-canon, and superseded-ignored cases
- [x] 11.3 Test every illegal transition is refused and every legal transition succeeds
- [x] 11.4 Test canon writes are denied through relative, absolute, symlinked, and traversal path forms
- [x] 11.5 Test token rejection for fabricated, reused, expired, and content-mismatched tokens
- [x] 11.6 Test promotion rollback by injecting a mid-transaction write failure and asserting byte-identical pre-promotion canon content
- [x] 11.7 Test interrupted promotion recovery by terminating the process mid-transaction
- [x] 11.8 Test that an injected directive inside a fixture chapter produces a finding and causes no canon mutation
- [x] 11.9 Test revert success and test revert refusal when a later promotion conflicts
- [x] 11.10 Test migration idempotence and content preservation against the golden fixture
