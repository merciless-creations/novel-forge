# Design — Harden Installer

## Context

`setup.sh` is 728 lines of bash that installs background daemons, a container, three MCP servers, and a git repository onto a non-technical novelist's machine. It has no tests, no CI, and no shellcheck. Its failure mode is not crashing — it is succeeding loudly while leaving the system broken.

Three concrete shapes produce that failure mode. First, `|| true` terminators on install commands whose error output is already redirected to `/dev/null`, immediately followed by an unconditional success log. Second, the absence of any post-install verification: nothing starts an MCP server, nothing exercises the model provider, nothing opens the container's port. Third, unpinned acquisition — two `git clone` calls with no ref, a Docker image on `:latest`, and `uv`/`pip` installs with no version constraints — so the install is a function of what upstream happens to look like on the day it runs.

Secret handling has a platform asymmetry that makes the obvious fix dangerous. `generate_env_file()` already writes `~/.config/novel-forge/env` with mode 600, and the systemd unit reads it via `EnvironmentFile=-%h/.config/novel-forge/env`. The launchd plist does not reference that file at all; its `ProgramArguments` sources `~/.zshrc` and relies on the `export` lines that `configure_api_keys()` appends there. Removing the shell-rc write — correct in isolation — would strip every macOS installation of its keys. The ordering constraint is therefore part of the specification, not an implementation detail.

The audience constraint shapes everything else. The target user cannot read a stack trace, cannot diagnose a dead MCP server, and will not know that a review which returns no findings is a broken review rather than a clean chapter. Every ambiguity must be resolved at install time, by the installer, in language the author can act on.

## Goals / Non-Goals

**Goals:**

- Make every success claim in the installer evidence-backed, so a green run means a working system.
- Make installation deterministic across time by pinning everything fetched from the network.
- Verify the product's core capability — reviewing a chapter — before declaring the install complete.
- Consolidate secrets into one protected file that every service manager reads the same way, sequencing the macOS fix ahead of the shell-rc removal.
- Give the installation a version identity so re-run, upgrade, and uninstall become distinct, safe operations.

**Non-Goals:**

- Rewriting the installer in another language. Bash remains appropriate for a bootstrap that must run before any runtime is guaranteed present.
- Supporting platforms beyond Linux and macOS. `lib/platform.sh` already exits on anything else and that stays.
- Secret encryption at rest or integration with an OS keychain. File permissions plus a single location is the proportionate control; keychain integration would add a second platform asymmetry of exactly the kind this change removes.
- Offline installation. Pinning makes installs reproducible, not network-free.
- Changing which components exist. Removing Mem0 and making Graphiti opt-in belong to `trim-mcp-provisioning`; this change only makes whatever is installed honest about its state.

## Decisions

### Verification is a distinct phase, not inline assertions

Each install step is split into an action and a check, and the check is what authorises the success log. The checks are collected into a verification phase that can also be run standalone, because the same logic serves three callers: post-install verification, idempotent re-run repair, and a future diagnostic command the user can run when something stops working. Writing the checks inline inside each install function would make them unavailable to the latter two.

**Rejected**: keeping `|| true` and adding a verification phase on top. The suppressed exit status is not merely redundant with a later check — it destroys the information about *which* strategy failed, which is what the user needs to fix their machine.

### Review verification uses a fixture with known violations

Verifying that the model provider returns *a* response proves authentication works, not that the editorial pipeline works. A fixture chapter containing deliberate, unambiguous violations — a wrong front-matter field, a forbidden dialogue tag, a sentence opening with a character name — turns verification into an end-to-end assertion. The notable consequence is inverted: **zero findings is a failure**, because the only way to review this fixture and find nothing is for the pipeline to be broken.

The fixture must stay crude. Verification checks that the machinery runs, not that the model is good, so the assertion is "at least one finding", never "these specific findings". A tighter assertion would make the installer fail on model variation, which is noise the author cannot act on.

**Rejected**: skipping review verification because it costs an API call. The call costs a fraction of a cent; the alternative is shipping installs that cannot do the one thing the product is for.

### Pins live in one file, resolved at install time

A single pins file records the tag or commit for each cloned repository, the exact image version for the container, and version constraints for packages. Setup reads it rather than embedding refs at call sites. This makes the upgrade story tractable — bumping a dependency is a one-line diff in a reviewable file — and makes the version marker meaningful, since the marker records the *resolved* pins rather than just the framework version.

An unresolvable pin is a hard failure. Falling back to the latest available version on a missing tag would reintroduce exactly the non-determinism the pins exist to remove, while now also lying about which version is installed.

### The version marker records resolved state, not intent

The marker is written only on success and contains the framework version, the timestamp, and the pins as resolved. Recording resolved pins rather than requested pins means an upgrade can tell whether a dependency actually changed, and a diagnostic can tell whether the running system matches the manifest.

A marker newer than the installer is a refusal, not a downgrade. Silently downgrading a user who ran a newer installer first would apply migrations in reverse against state those migrations have never seen.

### Secrets: fix the consumer before removing the producer

The macOS plist is taught to source `~/.config/novel-forge/env` and the migration verifies the agent starts with secrets available. Only then is the shell-rc write withdrawn and the legacy `export` lines cleaned up. This ordering is specified rather than left to implementation because getting it backwards produces a silent breakage on one platform only — the class of bug least likely to be caught before release.

Cleanup of legacy lines is deliberately conservative. Lines the framework cannot positively identify as its own are left in place and reported, because the shell configuration is the user's file and a false positive there is worse than a leftover duplicate.

**Rejected**: having launchd read the shell config *and* the env file during a transition period. Two sources of truth for a secret is the condition this change exists to end, and a transition period is how that condition becomes permanent.

### Idempotent re-run repairs rather than reinstalls

With a version marker present and matching, re-running setup runs the verification phase and repairs only what fails. This is what makes the installer usable as a recovery tool — the realistic support path for a non-technical user is "run the installer again", and that must not duplicate services, append configuration, or clobber working state.

### Uninstall preserves author content by default

Uninstall removes framework-owned artefacts: services, container, installed binaries, MCP server directories, framework configuration. The novels repository is never touched without explicit opt-in, and the secret store is treated as user data. The asymmetry is intentional — a user who uninstalls to troubleshoot and loses their manuscripts has suffered a catastrophe the framework caused.

## Risks / Trade-offs

**Failing fast will look like a regression.** Users whose installs were quietly broken will now see setup exit non-zero where it previously printed success. This is the change working as intended, but the error messages must name the component, show the real error, and state what the user can do. Mitigation: every failure path is required to produce actionable text, and the summary distinguishes failed from skipped so a user who declined an optional component is not told their install is broken.

**Pinning creates maintenance load.** Pinned dependencies go stale and require deliberate bumps. Accepted: the alternative is an installer whose behaviour drifts without any change to this repository, which is strictly worse to support.

**Review verification adds an API call and a dependency on provider availability.** A provider outage during install becomes an install failure. Mitigated by distinguishing "provider rejected the request" (hard failure — the configuration is wrong) from "provider unreachable" (recorded as unverified, surfaced in the summary), so a transient outage degrades the claim rather than blocking the install.

**MCP health checks require starting servers in a context that may differ from service runtime.** A server that handshakes under the installer's environment but fails under systemd would pass verification and still be broken. Mitigated by running health checks through the same environment loading the services use, which the secret-store consolidation makes possible for the first time.

**Upgrade migrations are new machinery with no existing test surface.** A failed migration leaving an installation half-converted is the worst outcome in this change. Mitigated by requiring migrations to record the last successfully applied step in the marker, and by requiring the macOS secret migration specifically to verify before proceeding.

## Migration Plan

1. Add the pins file and switch all fetches to read from it. Behaviour is otherwise unchanged; this is purely determinism.
2. Split each install step into action and check, remove `|| true`, and stop redirecting error output. Setup now fails where it previously continued.
3. Add the verification phase, the bundled review fixture, and the honest summary.
4. Write the launchd plist change so the agent sources the secret store, and ship the migration that verifies agent startup with secrets available. **This step must complete before step 5.**
5. Remove the shell-rc write, migrate any values found only in shell configuration into the secret store, and clean up framework-written `export` lines conservatively.
6. Add the version marker, the idempotent re-run path, the upgrade dispatcher, and uninstall.
7. Correct the stale port references in `README.md` at lines 160, 262, and 472.

Steps 1–3 are independently shippable. Steps 4 and 5 are a single ordered unit and must not be split across releases. Steps 6 and 7 are independent of the rest.

## Open Questions

- **Where does the pins file live and what format?** A plain `pins.env` of shell-sourceable assignments requires no new tooling in a bash installer; structured YAML would be more expressive but adds a parser dependency to the bootstrap path. Leaning toward the former.
- **Should uninstall offer to remove the secret store?** It is user data by the reasoning above, but leaving provider keys on disk after a user has deliberately removed the framework is arguably its own problem. Likely an explicit prompt rather than a default either way.
- **What is the minimum version floor for OpenCode?** The plugin surface read from the installed package is 1.19.3 and upstream is at 1.19.6, but this change does not depend on plugin APIs. The floor should be whatever version first supports the configuration keys the generated `opencode.json` uses, which needs confirming before preflight can enforce it.
- **Does review verification belong in setup or in a separate `doctor` command?** Running it in setup catches the broken-install case at the only moment the user is paying attention; running it separately keeps setup faster and cheaper. Current position is both, sharing the same implementation.
