# Design — Trim MCP Provisioning

## Context

The installer provisions three MCP servers plus a database container. The editorial workflow uses one of them. The cost of the other two is not merely wasted disk: Mem0 collects an API key the framework never uses, AI Writers Workshop cannot be verified as a maintained public package yet its dependent skill has no behaviour defined for its absence, and Graphiti's upstream explicitly describes its MCP server as an experimental reference implementation without authentication, authorization, or prompt-injection protection.

That last point interacts badly with what this product does. The pipeline's entire purpose is ingesting documents the author received from elsewhere — manuscripts, edits, notes — and feeding them to an agent. A knowledge store with no input-trust protections sitting in that path, enabled by default, is a poor arrangement. Its backing store makes it concrete: FalkorDB runs with `-p 6379:6379` on an unpinned `:latest` image, which publishes an unauthenticated database to every interface on the machine.

The scoping defect compounds it. The generated configuration sets a single fallback group identifier, while the editorial instructions require per-series scoping and warn that omitting the scope parameter sends writes to the fallback where they become unretrievable. The `story-memory` skill states that warning and then demonstrates a query that omits the parameter. Correctness currently depends on the agent following prose over example, which is the wrong way round.

## Goals / Non-Goals

**Goals:**

- Remove the component nothing calls, including its credential prompt.
- Make the remaining optional components opt-in and honestly labelled.
- Close the network exposure of the provisioned database.
- Make the generated configuration's enablement flags true statements.
- Require dependent skills to define degraded behaviour rather than assuming their server exists.
- Fix the scoping examples that teach the mistake the documentation warns against.

**Non-Goals:**

- Replacing Graphiti with an alternative store. Whether persistent editorial memory is worth its complexity is a product question this change does not answer; it only stops the current answer being imposed by default.
- Designing a local-embedding profile to remove the provider dependency. Upstream now supports it, but adopting it is a separate evaluation with its own failure modes around structured extraction quality.
- Removing AI Writers Workshop entirely. It may be genuinely useful; it is simply not verifiable as a dependency a stranger's install should assume.
- Authenticating the provisioned database. Loopback binding is the proportionate control for a single-user local service; credentials add a secret to manage for no additional protection against the threat that matters here.

## Decisions

### Mem0 is removed rather than made optional

An optional component still costs a prompt, a documentation entry, a code path, and a support question. A component with no caller has no case for any of that. Removal includes the credential prompt, which is the part that actively misleads — asking a novelist for an API key implies the framework will use it.

Upgrade removes it from existing installations and reports the removal, rather than leaving an orphan behind for the user to discover.

### Optional components default to declined

Opt-in rather than opt-out, with the limitations stated in the prompt rather than in documentation the user will not read at install time. For an experimental component, the prompt states which security controls are missing and what accepting means. Burying that in a README while defaulting to install is the pattern this change exists to end.

Non-interactive installs treat optional components as declined unless explicitly selected by flag, so automation never silently accepts an experimental component.

### Loopback binding, not authentication

The provisioned database serves a single local process on the author's own machine. Publishing it on all interfaces has no benefit and a clear cost. Binding to loopback removes the exposure in one line with no new secret to store, rotate, or leak.

The rebinding applies on upgrade and is reported, because a user who deliberately arranged remote access will otherwise see an unexplained breakage.

**Rejected**: adding a password. It protects against a weaker threat than loopback binding does, while adding a credential to the secret store for a service that needs no credential once it is unreachable.

### Enablement flags must be true

The current configuration marks a component enabled regardless of whether its credential exists or its install succeeded. That turns a configuration file into a claim the system cannot back. The rule is that enabled means installed, credentialed, and verified — anything else is disabled or absent. This depends on the health checks specified in `harden-installer`, which is why these two changes are closely coupled.

### Degradation is a skill-file requirement, not runtime detection

Skills are prose instructions, so the degraded path has to be written into the skill rather than inferred by machinery. Each dependent skill must state what it does without its server: which part of its function still runs, what it reports as unavailable, and — the clause that matters most — that it must not supply from its own knowledge a value the absent server would have provided. A model asked for a narrative pattern definition by a skill whose lookup server is down will cheerfully produce one, and the result is indistinguishable from a real lookup.

### Scoping is fixed in the examples, not just the warnings

Every documented call to a scoped store gains the explicit scope parameter, and a check fails on any example that omits it. Examples are what get copied; a warning that the examples contradict is worse than no warning, because it reads as proof that the fallback is acceptable in practice.

### Services are located by label, not by name

Recovery instructions query for a label the framework applies at provisioning time. Assuming a fixed container name risks starting an unrelated service that happens to share it — on a developer's machine, a generically named database container is not a hypothetical collision.

## Risks / Trade-offs

**Removing Mem0 breaks nothing but looks like capability loss.** The upgrade report must state plainly that the component was unused. Users who assumed it was doing something will want to know what replaced it; the answer is that nothing did, because nothing called it.

**Opt-in Graphiti means most installations have no persistent editorial memory.** This is a real reduction in the product's ambition — cross-session memory is what distinguishes it from a stateless reviewer. Accepted here because the current default-on arrangement installs an explicitly experimental, unauthenticated component into an untrusted-document pipeline. Whether to restore it as a default, and on what substrate, is a product decision that should follow a safe baseline rather than precede it.

**Loopback rebinding breaks deliberate remote access.** Any user who arranged to reach the store from another machine loses that. Mitigated by reporting the change explicitly on upgrade; not mitigated by an opt-out, because an opt-out for an unauthenticated database is a footgun with a switch on it.

**Degradation clauses are prose and therefore unenforceable at runtime.** A skill can state it must not fabricate and the model can fabricate anyway. The clause still reduces the rate, and the structural fix — not having the skill installed when its server is absent — is available for the opt-in components specifically because they are now opt-in.

## Migration Plan

1. Remove Mem0 from the installer, the credential prompts, the generated configuration, and documentation. Add an upgrade step that removes it from existing installations and reports the removal.
2. Bind the provisioned database to loopback and pin its image. Add an upgrade step that rebinds existing containers and reports the change.
3. Convert AI Writers Workshop and Graphiti to opt-in with limitations stated at the prompt. Existing installations keep what they already have.
4. Make enablement flags conditional on installed, credentialed, and verified. Requires the health checks from `harden-installer`.
5. Add degraded-behaviour sections to `story-memory` and `narrative-workshop`.
6. Fix every scoped-store example to supply the scope parameter, add the check that enforces it, and define timeout, retry, and failure handling for store writes.
7. Replace fixed-name service recovery with label-based lookup.

Step 4 depends on `harden-installer`. The rest are independent.

## Open Questions

- **Should an installation that declines Graphiti also skip deploying `story-memory`?** Not deploying it is the stronger guarantee against fabricated recall, but it means the skill set varies by installation, which complicates the manifest parity check in `fix-framework-deployment`. Current position is to deploy it with an explicit degraded path.
- **What label scheme identifies provisioned services?** A single framework label is simplest; a label carrying the install identifier would let multiple installations coexist on one machine. Unclear whether that case is worth supporting.
- **Does AI Writers Workshop belong in this repository's install path at all?** If it cannot be verified as publicly maintained, the honest options are vendoring it, documenting it as a first-party optional add-on with its own install instructions, or dropping it. Opt-in is the holding position, not the answer.
- **What replaces persistent editorial memory if Graphiti stays opt-in long-term?** Versioned decision and review files in the author's repository would be diffable, greppable, and need no service — but they are not a graph, and the cross-chapter queries the graph was meant to serve would need a different mechanism.
