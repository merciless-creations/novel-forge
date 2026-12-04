## 1. Test harness

- [x] 1.1 Add `tests/` with a minimal Bash test runner that reports pass/fail counts and exits non-zero on failure
- [x] 1.2 Add a fixture builder that constructs archives on demand: benign, traversal-with-spaces, absolute-path, symlink, zip-bomb, empty-name `.zip`, and duplicate-content
- [x] 1.3 Add a sandbox helper that creates an isolated temporary HOME with DropZone, inbox, and archive trees, and tears it down after each test
- [x] 1.4 Add `shellcheck` to the repository and resolve existing findings in `lib/watcher.sh` and `lib/platform.sh`
- [x] 1.5 Add a GitHub Actions workflow running `shellcheck` and the test suite on Linux and macOS runners — shellcheck runs on Linux only; its analysis reads script text and does not vary by platform

## 2. Platform support

- [x] 2.1 Add `NF_INBOX_TMP_DIR`, `NF_INBOX_READY_DIR`, `NF_INBOX_QUARANTINE_DIR`, `NF_ARCHIVE_DIR`, and `NF_LOCK_PATH` to `lib/platform.sh`
- [x] 2.2 Add an `nf_sha256` wrapper resolving to `sha256sum` on Linux and `shasum -a 256` on macOS, failing loudly if neither is present
- [x] 2.3 Add an `nf_new_job_id` helper using `uuidgen`, `/proc/sys/kernel/random/uuid`, or an epoch-plus-random fallback
- [x] 2.4 Add preflight verification that the installed `unzip` supports `-Z1`, and fail the install with a clear message if it does not

## 3. Locking

- [x] 3.1 Implement `nf_acquire_lock` using atomic `mkdir` with the owning PID written inside
- [x] 3.2 Implement stale-lock reclamation by checking whether the recorded PID is still live
- [x] 3.3 Implement `nf_release_lock` and register it on `EXIT`, `INT`, and `TERM` traps
- [x] 3.4 Test: two concurrent intake invocations each produce a complete job directory with no interleaving
- [x] 3.5 Test: a lock directory containing a dead PID is reclaimed rather than blocking forever

## 4. Archive safety validation

- [x] 4.1 Replace the `awk '{print $NF}'` parse in `validate_zip_safety` with `unzip -Z1` full-path reading
- [x] 4.2 Reject entries that are absolute, contain a `..` segment, or normalize outside the extraction root
- [x] 4.3 Reject archives containing symbolic-link entries, detected via `unzip -Z` long format
- [x] 4.4 Enforce configurable maximum entry count, maximum total uncompressed size, and maximum compression ratio, naming the exceeded limit on rejection
- [x] 4.5 Test: traversal entry named `../../my notes/evil.docx` is rejected
- [x] 4.6 Test: absolute-path entry is rejected
- [x] 4.7 Test: symlink entry is rejected
- [x] 4.8 Test: each resource limit independently triggers rejection with the correct reason code
- [x] 4.9 Test: a benign archive containing spaces and Unicode in filenames passes validation and extracts correctly

## 5. Transactional intake

- [x] 5.1 Implement job-identifier assignment that never derives any path component from the dropped filename
- [x] 5.2 Move the dropped file into the archive directory as the first durable action, before extraction
- [x] 5.3 Implement archive collision handling: deduplicate identical checksums, suffix differing content
- [x] 5.4 Extract into `tmp/<job-id>/` and publish by atomic rename into `ready/<job-id>/`
- [x] 5.5 Remove the `rm -f "$zip_path"` source deletion from the codebase
- [x] 5.6 Remove the `rm -rf "$inbox_path"` pre-extraction clear from the codebase
- [x] 5.7 Constrain every remaining recursive removal to paths beneath the current job's `tmp/` directory
- [x] 5.8 Implement quarantine on failure by moving `tmp/<job-id>/` to `quarantine/<job-id>/`
- [x] 5.9 Test: a file named exactly `.zip` is rejected as unnamed and the inbox tree is left intact
- [x] 5.10 Test: the dropped file is still present in the archive after both a successful and a failed run
- [ ] 5.11 Test: killing the process mid-extraction leaves no directory in `ready/` — deferred: atomicity is structural (single rename); no kill-mid-extraction test written
- [x] 5.12 Test: processing a new drop leaves pre-existing `ready/` job directories unmodified

## 6. Input formats

- [x] 6.1 Accept bare `.docx` and `.md` drops by creating a job directory containing the single file
- [x] 6.2 Reject a dropped filename that consists only of a recognized extension with no base name
- [x] 6.3 Notify the author when a file with an unsupported extension is dropped, naming the supported formats, and leave the file in place
- [x] 6.4 Test: a bare `.docx` drop reaches the ready state
- [x] 6.5 Test: an unsupported extension produces a notification and the file remains in the DropZone

## 7. Provenance

- [x] 7.1 Write `manifest.json` into each job directory with source filename, SHA-256, entry list, job identifier, acceptance and completion timestamps, and outcome
- [x] 7.2 Record a machine-readable reason code on every failure outcome
- [x] 7.3 Detect duplicate source checksums against the archive and record the prior job identifier in the manifest
- [x] 7.4 Test: manifest contents are correct and parseable for success, failure, and duplicate cases

## 8. Watch loop and notification

- [x] 8.1 Replace the pipe-into-`while read` Linux loop with process substitution so the body runs in the parent shell
- [x] 8.2 Apply the same structure to the macOS `fswatch` loop
- [x] 8.3 Move notification to strictly after the job reaches `ready/`
- [x] 8.4 On exhausted notification retries, leave the job in `ready/` and notify the author that content was saved but review did not start
- [x] 8.5 Stop discarding notification errors with `2>/dev/null`; log them to the job manifest
- [x] 8.6 Test: with the review agent unreachable, the job remains in `ready/` and the archive is retained

## 9. Integration

- [x] 9.1 Update `install_watcher` in `setup.sh` to create `tmp/`, `ready/`, `quarantine/`, and the archive directory with appropriate permissions
- [x] 9.2 Update `.opencode/skills/manuscript-processor/SKILL.md` to read from `ready/<job-id>/` and consume the manifest
- [x] 9.3 Implement upgrade migration of existing `.inbox/<name>/` directories into `ready/<job-id>/` with a synthesized manifest marked as migrated
- [x] 9.4 Update `README.md` to describe the archive directory and the quarantine path
- [x] 9.5 End-to-end test: drop a real multi-chapter archive, confirm the job reaches `ready/` with a correct manifest and a retained archive copy
