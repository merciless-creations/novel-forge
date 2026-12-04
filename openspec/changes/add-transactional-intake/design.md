## Context

`lib/watcher.sh` is 232 lines of Bash that self-describes as "DUMB — only moves files and notifies OpenCode". The intent is sound: keep the watcher free of editorial logic. The implementation, however, performs destructive filesystem operations on paths derived from untrusted filenames, and it treats the author's dropped file as disposable.

Current flow: `wait_for_file_complete()` polls size stability → `validate_zip_safety()` greps `unzip -l` output → the target inbox directory is cleared with `rm -rf` → `unzip -q -o` extracts → `rm -f` deletes the source → `notify_opencode()` runs `opencode run --attach` with three retries.

Four verified defects, all in the destructive middle section:

| Location | Defect |
| --- | --- |
| `watcher.sh:171` + `:90` + `:108-112` | `[[ "$f" == *.zip ]]` matches `.zip`; `${f%.zip}` yields `""`; `rm -rf "${NF_INBOX_DIR}/"` |
| `watcher.sh:124-125` | Source deleted before the agent has succeeded |
| `watcher.sh:107-113` | Pre-existing inbox directory destroyed before extraction |
| `watcher.sh:43` | `awk '{print $NF}'` sees only the last token; spaces defeat traversal detection |

Constraints that shape the design: the watcher must stay dependency-light and POSIX-ish Bash across Linux and macOS; it runs unattended as a background service; and it handles the only copy of content an author may have spent months producing.

## Goals / Non-Goals

**Goals:**

- No intake code path can delete or overwrite author content, under any input.
- Intake is a transaction: it completes fully, or leaves inputs recoverable and reports why.
- Path construction is never a function of untrusted filename text.
- Archive safety validation is correct for filenames containing spaces, and bounded against resource exhaustion.
- Every job carries provenance sufficient to reconstruct what happened without the author's memory.

**Non-Goals:**

- Editorial processing, DOCX conversion, front-matter generation, or series detection. Those remain the agent's job and are unchanged by this proposal.
- Promotion of staged content into the manuscript tree. That boundary is specified separately in `add-canon-promotion-boundary`.
- Rewriting the watcher in another language. The value here is correctness, not a port.
- Retention policy and archive pruning. Archives accumulate; a later change may add pruning with author consent.

## Decisions

**Job identity is generated, not derived.** The root cause of the `rm -rf` bug is that a filesystem path was computed by string-stripping untrusted input. Rather than patch the specific `.zip` case, job directories are named by a generated identifier. The dropped filename becomes *data* recorded in the manifest, never a path component of the job directory. This retires the entire bug class, including variants nobody has enumerated yet.

Identifier source, in order of preference: `uuidgen` if present, else `/proc/sys/kernel/random/uuid`, else a composition of epoch nanoseconds and `$RANDOM` with the PID. Portability matters more than cryptographic quality — the identifier needs uniqueness, not unpredictability.

**Directory layout.** Alternatives considered were a flat inbox with manifest files, and a status field inside each manifest. Directory-as-state was chosen because the atomic-rename primitive gives state transitions for free, and because a crashed process cannot leave a half-written status field.

```
~/novels/.inbox/
  tmp/<job-id>/        extraction in progress; never read by the agent
  ready/<job-id>/      atomically renamed from tmp/; agent reads here
  quarantine/<job-id>/ failed jobs, retained for inspection
~/.local/share/novel-forge/archive/   retained source files, never deleted
~/.local/state/novel-forge/intake.lock
```

`tmp/` and `ready/` must share a filesystem so that `mv` is a true atomic rename rather than a copy. Both live under `.inbox/`, which guarantees this.

**Archive validation uses `unzip -Z1` rather than `unzip -l`.** `-Z1` emits one entry path per line with no columns, so a filename containing spaces is read correctly — this is the direct fix for `watcher.sh:43`. Rejection rules: any entry that is absolute, contains a `..` path segment, or after normalization does not remain within the extraction root. Symlinks are detected via `unzip -Z` long format and rejected outright; a manuscript archive has no legitimate need for them.

Resource limits are read from `unzip -Z` totals before extraction, not discovered during it: maximum entry count, maximum total uncompressed bytes, and maximum compression ratio. Defaults are deliberately generous relative to real manuscripts (a 200-chapter novel in DOCX is a few hundred files and well under 100 MB) and are overridable by environment variable.

A subtlety worth stating: `unzip` consults its own central directory for these figures, and a crafted archive can lie. Validation is therefore necessary but not sufficient, which is why extraction also runs against a temporary directory that is discarded wholesale on any error.

**Source is archived by move, before extraction.** The source file moves from the DropZone into the archive directory as the first durable action of the job, before any extraction. This both removes it from the watched directory (preventing re-triggering) and guarantees retention. `rm -f` on the source is deleted outright from the codebase. On collision with an existing archived file, the checksums are compared: identical content is deduplicated against the existing entry, differing content is stored with a numeric suffix.

**Locking uses `mkdir`, not `flock`.** `flock(1)` is not present by default on macOS. `mkdir` is atomic on every POSIX filesystem and available everywhere. Staleness is handled by writing the owning PID into the lock directory and reclaiming the lock when that PID is no longer live.

**The watch loop no longer pipes into `while read`.** The current Linux loop pipes `inotifywait` into `while read`, which runs the loop body in a subshell — state changes and `exit` inside the body do not propagate. Process substitution (`while read ... done < <(inotifywait ...)`) keeps the body in the parent shell. This matters once the body manages a lock whose release must survive the iteration.

**Notification remains best-effort and strictly after durability.** The job reaches `ready/` before notification is attempted. If all retries fail, the job stays in `ready/`, the archive stays retained, and the author is told the content is safe but review did not start. Durability must never depend on an agent being reachable.

## Risks / Trade-offs

**Archives accumulate without bound** → Retention is the correct default for irreplaceable content, and manuscript archives are small. Pruning is deferred to a later change and must require explicit author consent; silent deletion is precisely the behavior being removed.

**Quarantined jobs accumulate and are never retried** → Accepted deliberately. Automatic retry of a job that failed validation risks looping on a malformed input. The author is notified with the quarantine path on each failure.

**Generated job identifiers are not human-readable** → The manifest records the original filename, and notifications quote it. Operators read manifests, not directory names.

**`unzip -Z1` is an Info-ZIP extension and is not universal** → Info-ZIP `unzip` is the default on Linux distributions and on macOS, and the watcher already depends on `unzip`. The implementation must verify `-Z1` support during preflight and fail the install loudly rather than silently falling back to the unsafe parse.

**More filesystem operations per drop** → Immaterial. Intake is triggered by human file drops, not throughput load.

**Changing the staging layout breaks the manuscript-processor skill's assumptions** → The skill currently expects `.inbox/<name>/`. It must be updated in the same change to read `ready/<job-id>/` and its manifest. Shipping the watcher rewrite without the skill update leaves the pipeline inert.

## Migration Plan

1. Extend `lib/platform.sh` with the new paths and a `sha256` wrapper (`sha256sum` on Linux, `shasum -a 256` on macOS).
2. Add preflight verification that `unzip -Z1` is supported.
3. Rewrite `lib/watcher.sh` against the new layout.
4. Update `install_watcher` in `setup.sh` to create `tmp/`, `ready/`, `quarantine/`, and the archive directory.
5. Update `manuscript-processor/SKILL.md` to read `ready/<job-id>/` plus manifest.
6. On upgrade, migrate any existing `.inbox/<name>/` directories into `ready/<generated-id>/` with a synthesized manifest marked as migrated. Do not delete them.

Rollback is a revert of `lib/watcher.sh`; the new directories are inert if unused, and no author content is removed by either direction.

## Open Questions

- Should the archive be committed to the novels git repository, or deliberately kept outside it? Committing gives free offsite backup when the author has a remote, but binary DOCX files bloat history permanently.
- Should a duplicate checksum short-circuit the job entirely, or proceed and let the agent decide? The spec currently requires notifying the author and proceeding.
- What are the right default resource limits? Proposed starting values: 5,000 entries, 500 MB uncompressed, ratio 100:1.
