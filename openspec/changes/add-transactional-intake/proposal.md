## Why

The file watcher destroys author data. A file named exactly `.zip` dropped into the DropZone deletes the entire inbox: `watcher.sh:171` matches it with the bash pattern `[[ "$filename" == *.zip ]]` (which matches leading dots), `watcher.sh:90` computes `inbox_name="${zip_filename%.zip}"` which yields the empty string, and `watcher.sh:108-112` then executes `rm -rf "${NF_INBOX_DIR}/"`.

Three further data-loss paths exist in the same 40 lines. The source archive is deleted with `rm -f "$zip_path"` (`watcher.sh:124-125`) *before* the agent has been notified, let alone succeeded — so a failed import loses the author's only copy. Any pre-existing `.inbox/<name>/` is cleared with `rm -rf` before extraction (`watcher.sh:107-113`), destroying in-flight work from a prior run. And the Zip Slip guard at `watcher.sh:43` parses only the final whitespace-delimited token of each `unzip -l` line (`awk '{print $NF}'`), so any archive entry whose filename contains a space evades path-traversal detection entirely.

Manuscripts are irreplaceable and frequently unbacked. Intake must become a transaction that either completes or leaves every input exactly as it was found.

## What Changes

- **BREAKING**: Intake no longer deletes the dropped file. Source archives move to an immutable, checksummed archive directory and are retained.
- **BREAKING**: Extraction targets a per-job UUID directory rather than a name derived from the filename, eliminating the empty-name class of bug entirely.
- Replace the `awk`-based archive safety check with a parser that reads full entry paths and additionally enforces limits on entry count, uncompressed size, compression ratio, symlinks, and absolute/traversal paths.
- Extract to a temporary location and publish via atomic rename, so a partially extracted job is never visible to the agent.
- Add an exclusive lock so concurrent drops cannot interleave.
- Accept bare `.docx` and `.md` drops, which are currently detected and silently ignored.
- Write a per-job manifest recording source checksum, entry list, timestamps, and outcome.
- Quarantine failed jobs instead of deleting them, and surface the failure to the author.

## Capabilities

### New Capabilities

- `manuscript-intake`: Crash-safe, transactional acceptance of author-dropped manuscript files into a staging area, including archive safety validation, atomic publication, provenance recording, and failure quarantine.

### Modified Capabilities

<!-- None. No OpenSpec specs exist yet for this repository. -->

## Impact

- `lib/watcher.sh` — substantially rewritten; `process_zip`, `validate_zip_safety`, and both platform watch loops are replaced.
- `lib/platform.sh` — new exported paths for the archive, jobs, quarantine, and lock directories.
- `setup.sh` — `install_watcher` must create the new directory tree.
- `.opencode/skills/manuscript-processor/SKILL.md` — the agent now reads from a job directory containing a manifest, not a name-derived inbox folder.
- New dependency on a checksum utility (`sha256sum` on Linux, `shasum -a 256` on macOS) — must be probed in `platform.sh`.
- Existing installations have no migration concern: the inbox is transient by design.
