# Design: Canon Promotion Boundary

## Context

Novel Forge's trust model is currently implicit. An agent reviewing a chapter holds the same filesystem authority as an agent repairing canon, and the separation between the two roles exists only as English prose in `AGENTS.md`. Three distinct risks share this single root cause: prompt injection from untrusted `.docx` content, hallucinated "helpful" repairs to canon, and the inverted source-of-truth hierarchy in which an unreviewed draft formally outranks a deliberately authored canon lock.

Two constraints shape the design. First, the target user is a non-technical novelist; any boundary that requires understanding capability models or writing permission rules will be bypassed. Second, the enforcement point must survive the agent being wrong, not merely the agent being adversarial — the common case is a well-intentioned model editing a file it should have only read.

A prior review established that this boundary is the highest-leverage single change available to the project, because it closes hallucinated fixes, injection, accidental overwrite, auditability, and rollback with one mechanism rather than five.

## Goals / Non-Goals

**Goals:**

- Make it structurally impossible for an agent to mutate accepted manuscript or canon content, as opposed to merely discouraged — understanding that this change's own layer (lifecycle vocabulary, staging/canon split, promotion, and the permission/predicate defence-in-depth) is necessary but not sufficient for full structural impossibility on its own. Any process sharing the author's own OS identity can bypass a configuration-only boundary; what this change can honestly claim is a verifying gate the agent cannot talk its way past, not a write that is physically impossible. Full structural impossibility — a write denied by the operating system itself, regardless of configuration — is specified separately in `enforce-canon-os-boundary`, sequenced after this change, which supplies the OS-level account separation this change's own Non-Goals correctly excludes.
- Define document status before designing any schema that depends on it, so `locks.yaml` can later be specified against a stable notion of "accepted".
- Preserve a complete, repository-local audit trail: what was promoted, from what source, on whose confirmation, and how to undo it.
- Keep the author's interaction cost proportional — confirm a batch of changes, not every file write.
- Degrade safely. A boundary failure must fail closed, refusing the write, never silently allowing it.

**Non-Goals:**

- Sandboxing the agent process at the OS level, in this change specifically. Containers, seccomp, and user namespaces are out of scope here; this design's own enforcement assumes a cooperative-but-fallible agent plus a verifying gate, not a hostile process with arbitrary syscall access. The OS-level account separation that closes this gap — and that the Goal above depends on for its "structurally impossible" half — is specified separately in `enforce-canon-os-boundary`, sequenced after this change; it is a non-goal here, not abandoned.
- Preventing an author from editing their own files directly. The boundary constrains agents, not humans. An author opening `locks.yaml` in a text editor is normal and supported.
- Detecting all prompt injection. The spec requires neutralising directives by treating imported text as data and reporting suspected injection; it does not claim reliable classification of adversarial prose.
- Cryptographic non-repudiation. Confirmation tokens establish that the author acted, not that a third party cannot forge local state given filesystem access.

## Decisions

### Authority follows status, not file location

The current hierarchy ranks manuscripts above canon files unconditionally. The intent behind that rule was sound — written prose is the real artefact, and canon files are derived notes — but it collapses when the manuscript in question has never been read by a human.

Replacing kind-ordering with status-ordering preserves the original intent for accepted work while removing the pathological case. Within a status tier the old ordering still applies, so an accepted manuscript still beats an accepted canon file and the canon file is reported as stale. The alternative considered was per-fact confidence scoring; it was rejected as unexplainable to the target user and impossible to validate deterministically.

### The ledger is append-only JSONL, separate from git history

Git already records what changed. It does not record *why a transition was permitted* — which artefact, which confirmation, which actor. Deriving that from commit messages would make the audit trail depend on message formatting discipline, which is exactly the class of prose-enforced invariant this project is trying to retire.

JSON Lines was chosen over a single JSON document because appends are atomic at the line level with `O_APPEND`, which matters when a promotion is interrupted. It was chosen over SQLite because the ledger must be diffable, mergeable, and readable in a pull request, and because adding a binary database to a Markdown repository raises the operational floor for a non-technical user.

The ledger duplicates status into front matter deliberately. Front matter is what an agent sees while reading a file; the ledger is what the validator trusts. Requiring the two to agree turns silent corruption into a reported reconciliation error.

### Enforcement is layered, and configuration alone is not trusted

The boundary is enforced at two points. OpenCode's permission configuration denies agent writes to canon paths, which handles the common case cheaply and gives the agent an immediate, legible refusal. Independently, the promotion operation is the only code path that writes to canon, and it validates its inputs regardless of how it was invoked.

Permission configuration alone was rejected as sufficient because it is a configuration file in a repository the agent can read, the rule syntax is pattern-based and therefore vulnerable to path forms the pattern did not anticipate, and a user upgrading from an older install may carry a stale `opencode.json`. Treating configuration as the only gate would mean a single mis-specified glob silently disables the entire boundary.

The second layer is cheap because the promotion operation must exist anyway. The cost is that a write attempted through an unanticipated channel is denied rather than redirected, which is the correct failure direction.

### Confirmation tokens bind to content hash, not to intent

The weakness in any "ask the user" gate is that the thing confirmed and the thing performed can diverge. Binding the token to the artefact's content hash closes the window in which an agent revises a staged proposal between the author reading it and the promotion executing.

Single-use and expiry are included for the same reason: a long-lived reusable token degrades into an ambient capability, which is what the design is trying to remove. Expiry also bounds the damage from a token captured in a transcript or log.

An alternative design — requiring the author to re-read a diff at promotion time — was rejected because it duplicates review effort and, in practice, trains the user to confirm without reading.

### One commit per promotion, created by the promotion operation

Agent-initiated commits are removed. The current `manuscript-processor` skill instructs the agent to commit, which means commit scope depends on the model's judgement about what is related, and on it having run `git status` first. Observed failure modes include committing unrelated in-progress author edits and committing without inspecting the diff.

Scoping the commit to exactly the promoted paths plus the ledger makes the commit a faithful record of the transaction and makes revert mechanical. The trade-off is that author edits made in the same window remain uncommitted; this is the safer default, since the alternative silently captures work the author did not intend to commit.

### Imported content is delimited as data, with honest limits

Imported text is wrapped in an untrusted-content boundary before it reaches a model, and the marker is chosen so that content cannot terminate it. Suspected directives produce findings rather than behaviour changes.

This is mitigation, not elimination. The design does not claim that delimiting defeats injection; it claims that the consequence of a successful injection is bounded, because the injected agent still cannot write to canon. Containment is doing the real work here, and the delimiting is defence in depth. Framing it the other way around would overstate what text-level mitigations achieve.

## Risks / Trade-offs

**The boundary adds a step the author did not previously have.** Today an agent can fix a typo directly; afterwards it must propose and the author must confirm. Mitigation: confirmation operates on batches, and a proposed-fix set can be accepted in one action. If the friction proves excessive in practice, the right relief valve is a narrower auto-accept scoped to a specific low-risk finding class, not a general exemption.

**Status must be kept accurate or the hierarchy misfires.** A series where everything is marked `accepted` out of convenience reproduces today's behaviour. Mitigation: migration assigns `accepted` only to pre-existing content, new intake always enters as `imported`, and the ledger makes bulk status changes visible in review.

**Two sources of status can diverge.** Front matter and ledger disagreeing is a new failure mode that does not exist today. Mitigation: disagreement is a hard validation error with both values reported, and the system is explicitly forbidden from silently preferring either.

**Rollback is not always safe.** Reverting a promotion whose paths were later modified could discard newer work. Mitigation: revert refuses in that case and names the conflicting transaction, trading automation for safety.

**Scope is larger than a bug fix.** This change touches the hierarchy, front matter, four skills, the installer, and the intake path. It is sequenced after transactional intake precisely because intake must already be non-destructive before a lifecycle is layered on top of it.

## Migration Plan

1. Ship the lifecycle vocabulary and ledger writer with no enforcement. Documents gain `status`; nothing is denied yet.
2. Run migration against existing series. Pre-existing content becomes `accepted`; content already marked `draft` becomes `imported`. Migration is idempotent and content-preserving apart from the inserted field.
3. Enable the promotion operation and switch intake to publish into staging. Agents may still write to canon at this stage; promotion is available but not mandatory.
4. Enable the region boundary. Agent writes to canon begin failing. This is the breaking step and is gated behind a version check that refuses to proceed if migration has not completed.
5. Remove agent-initiated commits from `manuscript-processor` and the review skills.

Rollback for the breaking step is to disable the permission rules; the promotion operation and ledger remain functional and harmless if unused.

## Open Questions

- **Where does the confirmation token surface for a non-technical user?** Resolved: the author's own terminal, through `novel-forge promote`. The browser chat was rejected rather than deferred. A confirmation elicited inside the agent's own surface is a confirmation the agent participates in, and the token exists precisely so that it cannot be synthesised; routing it back through the chat would hand the agent both halves. The author runs one command, reads the change list, types the confirmation, and pastes the issued token into the browser question when the agent asks for it.
- **Should `proposed` be persisted in front matter at all?** Proposals live in staging and may never touch the target file. Writing `status: proposed` into a canon-region file would itself require a canon write, which the boundary forbids. The likely resolution is that `proposed` exists only in staging artefacts and the ledger, and never appears in canon-region front matter — but the spec currently permits both readings.
- **What is the right granularity for canon fact provenance?** Per-fact provenance in `locks.yaml` is precise but verbose in a file the author edits by hand. Per-file or per-section provenance is lighter but makes the unsupported-fact check coarser. This should be settled when `locks.yaml` gets a schema, not before.
