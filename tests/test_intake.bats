#!/usr/bin/env bats

load 'helpers/common'
load 'helpers/fixtures'

setup() {
  nf_sandbox_setup
  nf_load_intake_lib
}

teardown() {
  nf_sandbox_teardown
}

nf_stub_unzip_entries() {
  local entries="$1"
  local fake_bin="${NF_TEST_TMP}/fake-bin"

  export NF_REAL_UNZIP
  NF_REAL_UNZIP="$(command -v unzip)"
  export NF_STUB_UNZIP_ENTRIES="$entries"
  mkdir -p "$fake_bin"
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'if [[ "$1" == "-Z1" ]]; then' \
    '  printf "%s\n" "$NF_STUB_UNZIP_ENTRIES"' \
    '  exit 0' \
    'fi' \
    'exec "$NF_REAL_UNZIP" "$@"' > "${fake_bin}/unzip"
  chmod +x "${fake_bin}/unzip"
  PATH="${fake_bin}:${PATH}"
  export PATH
}

# ─── Job isolation ──────────────────────────────────────────────────────────

@test "job directory is named by a generated identifier, not the source file" {
  nf_drop_fixture benign "book one.zip"
  nf_process_drop "${NF_DROPZONE}/book one.zip"

  [[ "$NF_JOB_ID" =~ ^[0-9a-f-]+$ ]]
  [ -d "${NF_INBOX_READY_DIR}/${NF_JOB_ID}" ]
  [ ! -e "${NF_INBOX_READY_DIR}/book one" ]
}

@test "a file named exactly .zip is rejected and the inbox tree is untouched" {
  nf_drop_fixture benign ".zip"
  local before after
  before="$(find "${NF_INBOX_DIR}" | sort)"

  run nf_process_drop "${NF_DROPZONE}/.zip"
  [ "$status" -ne 0 ]

  after="$(find "${NF_INBOX_DIR}" | sort)"
  [ "$before" = "$after" ]
  [ -f "${NF_DROPZONE}/.zip" ]
}

@test "a file named exactly .zip tells the author the name is the problem" {
  nf_drop_fixture benign ".zip"
  nf_process_drop "${NF_DROPZONE}/.zip" || true

  run nf_notifications
  [[ "$output" == *"no name, only an extension"* ]]
}

@test "a file named ..zip is processed normally inside its own job directory" {
  nf_drop_fixture benign "..zip"
  nf_process_drop "${NF_DROPZONE}/..zip"

  [ -d "${NF_INBOX_READY_DIR}/${NF_JOB_ID}" ]
  [ "$(nf_ready_jobs | wc -l)" -eq 1 ]
}

@test "a failed intake leaves unrelated author content byte-identical" {
  local author_file="${NF_NOVELS_DIR}/ember-sea/canon/characters.md"
  local before
  mkdir -p "$(dirname "$author_file")"
  printf '%s\n' 'Mara keeps the brass compass.' '日本語の設定も保持する。' > "$author_file"
  before="$(nf_sha256 "$author_file")"
  nf_drop_fixture traversal "bad.zip"

  run nf_process_drop "${NF_DROPZONE}/bad.zip"

  [ "$status" -ne 0 ]
  [ -f "$author_file" ]
  [ "$(nf_sha256 "$author_file")" = "$before" ]
}

# ─── Source preservation ────────────────────────────────────────────────────

@test "the dropped file is archived byte-identically on success" {
  nf_drop_fixture benign "book one.zip"
  local original
  original="$(nf_sha256 "${NF_DROPZONE}/book one.zip")"

  nf_process_drop "${NF_DROPZONE}/book one.zip"

  [ -f "${NF_ARCHIVE_DIR}/book one.zip" ]
  [ "$(nf_sha256 "${NF_ARCHIVE_DIR}/book one.zip")" = "$original" ]
}

@test "the dropped file is retained after a failed import" {
  nf_drop_fixture traversal "bad.zip"
  local original
  original="$(nf_sha256 "${NF_DROPZONE}/bad.zip")"

  run nf_process_drop "${NF_DROPZONE}/bad.zip"
  [ "$status" -ne 0 ]

  [ -f "${NF_ARCHIVE_DIR}/bad.zip" ]
  [ "$(nf_sha256 "${NF_ARCHIVE_DIR}/bad.zip")" = "$original" ]
}

@test "archiving differing content under a taken name keeps both files" {
  nf_drop_file "notes.md" "first version"
  local first
  first="$(nf_sha256 "${NF_DROPZONE}/notes.md")"
  nf_process_drop "${NF_DROPZONE}/notes.md"

  nf_drop_file "notes.md" "second version"
  local second
  second="$(nf_sha256 "${NF_DROPZONE}/notes.md")"
  nf_process_drop "${NF_DROPZONE}/notes.md"

  [ "$(nf_sha256 "${NF_ARCHIVE_DIR}/notes.md")" = "$first" ]
  [ "$(nf_sha256 "${NF_ARCHIVE_DIR}/notes.md.1")" = "$second" ]
}

@test "archiving identical content keeps a single copy" {
  nf_drop_file "notes.md" "same bytes"
  nf_process_drop "${NF_DROPZONE}/notes.md"

  nf_drop_file "notes.md" "same bytes"
  nf_process_drop "${NF_DROPZONE}/notes.md"

  [ -f "${NF_ARCHIVE_DIR}/notes.md" ]
  [ ! -e "${NF_ARCHIVE_DIR}/notes.md.1" ]
}

# ─── Archive safety validation ──────────────────────────────────────────────

@test "a traversal entry containing spaces is rejected" {
  nf_drop_fixture traversal "bad.zip"

  run nf_process_drop "${NF_DROPZONE}/bad.zip"
  [ "$status" -ne 0 ]

  [ "$(nf_ready_jobs | wc -l)" -eq 0 ]
  [ "$(nf_quarantined_jobs | wc -l)" -eq 1 ]
  [ ! -e "${NF_TEST_TMP}/my notes" ]
}

@test "a traversal archive records the traversal reason code" {
  nf_drop_fixture traversal "bad.zip"
  nf_process_drop "${NF_DROPZONE}/bad.zip" || true

  [ "$NF_FAIL_REASON" = "traversal_entry" ]
}

@test "an absolute path entry is rejected" {
  nf_drop_fixture absolute "bad.zip"
  nf_process_drop "${NF_DROPZONE}/bad.zip" || true

  [ "$NF_FAIL_REASON" = "absolute_entry" ]
  [ "$(nf_ready_jobs | wc -l)" -eq 0 ]
}

@test "a backslash separator entry is rejected" {
  nf_drop_fixture backslash "bad.zip"
  nf_process_drop "${NF_DROPZONE}/bad.zip" || true

  [ "$NF_FAIL_REASON" = "backslash_entry" ]
}

@test "a symbolic link entry is rejected" {
  nf_drop_fixture symlink "bad.zip"
  nf_process_drop "${NF_DROPZONE}/bad.zip" || true

  [ "$NF_FAIL_REASON" = "symlink_entry" ]
  [ "$(nf_ready_jobs | wc -l)" -eq 0 ]
}

@test "a symbolic link buried in a large archive is still rejected under pipefail" {
  nf_drop_fixture symlink-buried "sneaky.zip"

  set -o pipefail
  NF_FAIL_REASON=""
  nf_validate_archive "${NF_DROPZONE}/sneaky.zip" && status=accepted || status=rejected
  set +o pipefail

  [ "$status" = "rejected" ]
  [ "$NF_FAIL_REASON" = "symlink_entry" ]
}

@test "an archive above the entry limit is rejected" {
  NF_MAX_ENTRIES=1
  nf_drop_fixture benign "book.zip"
  nf_process_drop "${NF_DROPZONE}/book.zip" || true

  [ "$NF_FAIL_REASON" = "too_many_entries" ]
}

@test "an archive above the size limit is rejected" {
  NF_MAX_UNCOMPRESSED_BYTES=1
  nf_drop_fixture benign "book.zip"
  nf_process_drop "${NF_DROPZONE}/book.zip" || true

  [ "$NF_FAIL_REASON" = "too_large" ]
}

@test "an archive above the compression ratio limit is rejected" {
  nf_drop_fixture bomb "book.zip"
  nf_process_drop "${NF_DROPZONE}/book.zip" || true

  [ "$NF_FAIL_REASON" = "ratio_exceeded" ]
}

@test "an archive declaring no entries is rejected" {
  nf_drop_fixture empty "book.zip"
  nf_process_drop "${NF_DROPZONE}/book.zip" || true

  [ "$NF_FAIL_REASON" = "empty_archive" ]
}

@test "a file that is not an archive is rejected as unreadable" {
  nf_drop_fixture corrupt "book.zip"
  nf_process_drop "${NF_DROPZONE}/book.zip" || true

  [ "$NF_FAIL_REASON" = "unreadable_archive" ]
}

@test "a benign archive with spaces and unicode extracts correctly" {
  nf_drop_fixture benign "book one.zip"
  nf_process_drop "${NF_DROPZONE}/book one.zip"

  local content="${NF_INBOX_READY_DIR}/${NF_JOB_ID}/content"
  [ -f "${content}/chapter one.docx" ]
  [ -f "${content}/sub dir/chapter two.docx" ]
  [ -f "${content}/notes/émile — résumé.md" ]
  [ "$(cat "${content}/chapter one.docx")" = "first chapter" ]
}

@test "an archive entry with invalid UTF-8 still imports into ready" {
  nf_drop_fixture benign "book.zip"
  nf_stub_unzip_entries $'notes/broken-\xe2.md'

  nf_process_drop "${NF_DROPZONE}/book.zip"

  [ -d "${NF_INBOX_READY_DIR}/${NF_JOB_ID}" ]
  [ "$(nf_ready_jobs | wc -l)" -eq 1 ]
  [ "$(nf_quarantined_jobs | wc -l)" -eq 0 ]
}

@test "an invalid UTF-8 archive entry is lossless in parseable manifest JSON" {
  nf_drop_fixture benign "book.zip"
  nf_stub_unzip_entries $'notes/broken-\xe2.md'

  nf_process_drop "${NF_DROPZONE}/book.zip"

  local manifest="${NF_INBOX_READY_DIR}/${NF_JOB_ID}/manifest.json"
  run python3 -c 'import json,sys; value=json.load(open(sys.argv[1], encoding="utf-8"))["entries"][0]; print(value); assert value.startswith("hex:"); assert bytes.fromhex(value[4:]) == bytes.fromhex(sys.argv[2])' "$manifest" "6e6f7465732f62726f6b656e2de22e6d64"
  [ "$status" -eq 0 ]
  [ "$output" = "hex:6e6f7465732f62726f6b656e2de22e6d64" ]
  [ "$(nf_manifest_field "$manifest" invalid_name)" = "hex:6e6f7465732f62726f6b656e2de22e6d64" ]
}

@test "the job summary explains an unreadable filename imported successfully" {
  nf_drop_fixture benign "book.zip"
  nf_stub_unzip_entries $'notes/broken-\xe2.md'

  nf_process_drop "${NF_DROPZONE}/book.zip"

  local summary="${NF_INBOX_READY_DIR}/${NF_JOB_ID}/untrusted-summary.txt"
  run grep -F "the file imported fine, but a filename could not be read as text" "$summary"
  [ "$status" -eq 0 ]
  run grep -F "hex:6e6f7465732f62726f6b656e2de22e6d64" "$summary"
  [ "$status" -eq 0 ]
}

@test "valid multibyte archive names round-trip without an escape or warning" {
  local entry='notes/é — 😀.md'
  nf_drop_fixture benign "valid.zip"
  nf_stub_unzip_entries "$entry"

  nf_process_drop "${NF_DROPZONE}/valid.zip"

  local manifest="${NF_INBOX_READY_DIR}/${NF_JOB_ID}/manifest.json"
  run python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["entries"][0])' "$manifest"
  [ "$status" -eq 0 ]
  [ "$output" = "$entry" ]
  [ "$(nf_manifest_field "$manifest" invalid_name)" = "None" ]
  run grep -F "Filename notice:" "${NF_INBOX_READY_DIR}/${NF_JOB_ID}/untrusted-summary.txt"
  [ "$status" -ne 0 ]
}

@test "an invalid UTF-8 traversal entry is still quarantined as unsafe" {
  nf_drop_fixture benign "bad.zip"
  nf_stub_unzip_entries $'../outside/broken-\xe2.md'

  nf_process_drop "${NF_DROPZONE}/bad.zip" || status=$?

  [ "${status:-0}" -ne 0 ]
  [ "$NF_FAIL_REASON" = "traversal_entry" ]
  [ "$(nf_ready_jobs | wc -l)" -eq 0 ]
  [ "$(nf_quarantined_jobs | wc -l)" -eq 1 ]
}

# ─── Atomic publication ─────────────────────────────────────────────────────

@test "a published job leaves nothing behind in the temporary area" {
  nf_drop_fixture benign "book.zip"
  nf_process_drop "${NF_DROPZONE}/book.zip"

  [ -z "$(find "${NF_INBOX_TMP_DIR}" -mindepth 1)" ]
}

@test "a failed job leaves nothing in ready and nothing in the temporary area" {
  nf_drop_fixture symlink "bad.zip"
  run nf_process_drop "${NF_DROPZONE}/bad.zip"
  [ "$status" -ne 0 ]

  [ "$(nf_ready_jobs | wc -l)" -eq 0 ]
  [ -z "$(find "${NF_INBOX_TMP_DIR}" -mindepth 1)" ]
}

@test "processing a new drop leaves earlier ready jobs unmodified" {
  nf_drop_fixture benign "first.zip"
  nf_process_drop "${NF_DROPZONE}/first.zip"
  local first_job="${NF_INBOX_READY_DIR}/${NF_JOB_ID}"
  local snapshot
  snapshot="$(find "$first_job" | sort)"

  nf_drop_fixture benign "second.zip"
  nf_process_drop "${NF_DROPZONE}/second.zip"

  [ -d "$first_job" ]
  [ "$(find "$first_job" | sort)" = "$snapshot" ]
  [ "$(nf_ready_jobs | wc -l)" -eq 2 ]
}

# ─── Quarantine ─────────────────────────────────────────────────────────────

@test "a failed job is preserved in quarantine with a failure manifest" {
  nf_drop_fixture traversal "bad.zip"
  nf_process_drop "${NF_DROPZONE}/bad.zip" || true

  local job="${NF_INBOX_QUARANTINE_DIR}/${NF_JOB_ID}"
  [ -d "$job" ]
  [ "$(nf_manifest_field "${job}/manifest.json" outcome)" = "failed" ]
  [ "$(nf_manifest_field "${job}/manifest.json" reason)" = "traversal_entry" ]
}

@test "the author is told the failure reason and the quarantine path" {
  nf_drop_fixture traversal "bad.zip"
  nf_process_drop "${NF_DROPZONE}/bad.zip" || true

  run nf_notifications
  [[ "$output" == *"traversal_entry"* ]]
  [[ "$output" == *"${NF_INBOX_QUARANTINE_DIR}/${NF_JOB_ID}"* ]]
}

# ─── Input formats ──────────────────────────────────────────────────────────

@test "a bare docx drop reaches the ready state" {
  nf_drop_file "chapter-01.docx" "not really docx but intake does not care"
  nf_process_drop "${NF_DROPZONE}/chapter-01.docx"

  [ -f "${NF_INBOX_READY_DIR}/${NF_JOB_ID}/content/chapter-01.docx" ]
  [ "$(nf_manifest_field "${NF_INBOX_READY_DIR}/${NF_JOB_ID}/manifest.json" outcome)" = "ready" ]
}

@test "a bare markdown drop reaches the ready state" {
  nf_drop_file "chapter-01.md" "# Chapter One"
  nf_process_drop "${NF_DROPZONE}/chapter-01.md"

  [ -f "${NF_INBOX_READY_DIR}/${NF_JOB_ID}/content/chapter-01.md" ]
}

@test "an unsupported extension is reported and the file is left in place" {
  nf_drop_file "manuscript.pdf" "pdf bytes"

  run nf_process_drop "${NF_DROPZONE}/manuscript.pdf"
  [ "$status" -ne 0 ]

  [ -f "${NF_DROPZONE}/manuscript.pdf" ]
  [ "$(nf_ready_jobs | wc -l)" -eq 0 ]
  run nf_notifications
  [[ "$output" == *".zip, .docx, and .md"* ]]
}

@test "a bare .docx name with no base name is rejected as unnamed" {
  nf_drop_file ".docx" "content"
  nf_process_drop "${NF_DROPZONE}/.docx" || true

  [ "$NF_FAIL_REASON" = "unnamed_file" ]
  [ -f "${NF_DROPZONE}/.docx" ]
}

@test "operating system metadata files are ignored without notifying the author" {
  nf_should_ignore_drop ".DS_Store"
  nf_should_ignore_drop "chapter.part"
  run nf_should_ignore_drop "chapter-01.docx"
  [ "$status" -ne 0 ]
}

# ─── Provenance ─────────────────────────────────────────────────────────────

@test "the manifest records source identity and extracted entries" {
  nf_drop_fixture benign "book one.zip"
  local checksum
  checksum="$(nf_sha256 "${NF_DROPZONE}/book one.zip")"
  nf_process_drop "${NF_DROPZONE}/book one.zip"

  local manifest="${NF_INBOX_READY_DIR}/${NF_JOB_ID}/manifest.json"
  [ "$(nf_manifest_field "$manifest" source_filename)" = "book one.zip" ]
  [ "$(nf_manifest_field "$manifest" source_sha256)" = "$checksum" ]
  [ "$(nf_manifest_field "$manifest" job_id)" = "$NF_JOB_ID" ]
  [ "$(nf_manifest_field "$manifest" outcome)" = "ready" ]
  [ "$(nf_manifest_field "$manifest" reason)" = "None" ]
  [ "$(nf_manifest_field "$manifest" duplicate_of)" = "None" ]

  run python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1], encoding="utf-8"))["entries"]))' "$manifest"
  [ "$output" = "3" ]
}

@test "timestamps are recorded in UTC for acceptance and completion" {
  nf_drop_file "chapter-01.md" "text"
  nf_process_drop "${NF_DROPZONE}/chapter-01.md"

  local manifest="${NF_INBOX_READY_DIR}/${NF_JOB_ID}/manifest.json"
  [[ "$(nf_manifest_field "$manifest" accepted_at)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]
  [[ "$(nf_manifest_field "$manifest" completed_at)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]
}

@test "duplicate content records the prior job identifier and notifies the author" {
  nf_drop_file "chapter-01.md" "identical text"
  nf_process_drop "${NF_DROPZONE}/chapter-01.md"
  local first_job="$NF_JOB_ID"

  nf_drop_file "chapter-01.md" "identical text"
  nf_process_drop "${NF_DROPZONE}/chapter-01.md"

  local manifest="${NF_INBOX_READY_DIR}/${NF_JOB_ID}/manifest.json"
  [ "$(nf_manifest_field "$manifest" duplicate_of)" = "$first_job" ]

  run nf_notifications
  [[ "$output" == *"same contents as an earlier import"* ]]
}

@test "a filename containing a quote produces parseable json" {
  nf_drop_file 'the "lost" chapter.md' "text"
  nf_process_drop "${NF_DROPZONE}/the \"lost\" chapter.md"

  local manifest="${NF_INBOX_READY_DIR}/${NF_JOB_ID}/manifest.json"
  [ "$(nf_manifest_field "$manifest" source_filename)" = 'the "lost" chapter.md' ]
}

@test "a dropped filename with invalid UTF-8 imports with lossless safe provenance" {
  local filename_hex="62726f6b656e2de22e6d64"
  local escaped_name="hex:${filename_hex}"
  local filename=$'broken-\xe2.md'
  local created=0
  nf_drop_file_with_hex_name "$filename_hex" "text" || created=$?

  if [ "$created" -eq 3 ]; then
    [ ! -e "${NF_DROPZONE}/${filename}" ]
    return 0
  fi
  [ "$created" -eq 0 ]

  nf_process_drop "${NF_DROPZONE}/${filename}"

  [ -d "${NF_INBOX_READY_DIR}/${NF_JOB_ID}" ]
  [ "$(nf_quarantined_jobs | wc -l)" -eq 0 ]
  [ -f "${NF_ARCHIVE_DIR}/${escaped_name}" ]
  [ -f "${NF_INBOX_READY_DIR}/${NF_JOB_ID}/content/${escaped_name}" ]
  [ "$NF_ARCHIVED_PATH" = "${NF_ARCHIVE_DIR}/${escaped_name}" ]
  local manifest="${NF_INBOX_READY_DIR}/${NF_JOB_ID}/manifest.json"
  run python3 -c 'import json,sys; data=json.load(open(sys.argv[1], encoding="utf-8")); value=data["source_filename"]; assert value == data["invalid_name"]; assert bytes.fromhex(value[4:]) == bytes.fromhex(sys.argv[2]); print(value)' "$manifest" "$filename_hex"
  [ "$status" -eq 0 ]
  [ "$output" = "$escaped_name" ]
}

# ─── Locking ────────────────────────────────────────────────────────────────

@test "a lock is acquired and released" {
  nf_acquire_lock 5
  [ -d "$NF_LOCK_PATH" ]
  [ "$(cat "${NF_LOCK_PATH}/pid")" = "$$" ]

  nf_release_lock
  [ ! -e "$NF_LOCK_PATH" ]
}

@test "a lock held by a live process blocks until the timeout" {
  mkdir -p "$NF_LOCK_PATH"
  printf '%s\n' "$$" > "${NF_LOCK_PATH}/pid"

  run nf_acquire_lock 1
  [ "$status" -ne 0 ]
  [[ "$output" == *"Timed out"* ]]
}

@test "a lock left by a dead process is reclaimed" {
  mkdir -p "$NF_LOCK_PATH"
  printf '%s\n' "999999" > "${NF_LOCK_PATH}/pid"

  run nf_acquire_lock 5
  [ "$status" -eq 0 ]
  [[ "$output" == *"no longer running"* ]]
}

@test "release only removes a lock this shell owns" {
  mkdir -p "$NF_LOCK_PATH"
  printf '%s\n' "999999" > "${NF_LOCK_PATH}/pid"
  NF_LOCK_HELD=0

  nf_release_lock
  [ -d "$NF_LOCK_PATH" ]
}

@test "two concurrent intake runs each produce a complete job" {
  nf_drop_fixture benign "first.zip"
  nf_drop_fixture benign "second.zip"

  local runner="${NF_TEST_TMP}/runner.sh"
  cat > "$runner" <<EOF
set -euo pipefail
source "${NF_REPO_ROOT}/lib/platform.sh"
source "${NF_REPO_ROOT}/lib/notify.sh"
source "${NF_REPO_ROOT}/lib/intake.sh"
nf_resolve_paths
nf_notify() { :; }
NF_FILE_SETTLE_INTERVAL=0
nf_acquire_lock 30
nf_process_drop "\$1"
nf_release_lock
EOF

  bash "$runner" "${NF_DROPZONE}/first.zip" > /dev/null 2>&1 &
  local pid1=$!
  bash "$runner" "${NF_DROPZONE}/second.zip" > /dev/null 2>&1 &
  local pid2=$!
  wait "$pid1"
  wait "$pid2"

  [ "$(nf_ready_jobs | wc -l)" -eq 2 ]

  local job
  while IFS= read -r job; do
    [ -f "${job}/manifest.json" ]
    [ "$(nf_manifest_field "${job}/manifest.json" outcome)" = "ready" ]
  done < <(nf_ready_jobs)
}

# ─── Notification is decoupled from durability ──────────────────────────────

@test "an unreachable review agent leaves the job ready and the archive retained" {
  # shellcheck source=lib/watcher.sh
  source "${NF_REPO_ROOT}/lib/watcher.sh"
  nf_stub_notifications
  NF_OPENCODE="false"
  NF_NOTIFY_ATTEMPTS=1
  NF_FILE_SETTLE_INTERVAL=0

  nf_drop_fixture benign "book.zip"
  run handle_drop "${NF_DROPZONE}/book.zip"

  [ "$(nf_ready_jobs | wc -l)" -eq 1 ]
  [ -f "${NF_ARCHIVE_DIR}/book.zip" ]

  local job
  job="$(nf_ready_jobs)"
  [ -f "${job}/notify.log" ]
  [ "$(nf_manifest_field "${job}/manifest.json" outcome)" = "ready" ]
}

@test "a bounded wait returns the command status when it finishes in time" {
  run nf_run_with_timeout 5 true
  [ "$status" -eq 0 ]
  run nf_run_with_timeout 5 false
  [ "$status" -eq 1 ]
}

@test "a bounded wait gives up on a command that never returns" {
  run nf_run_with_timeout 1 sleep 60
  [ "$status" -eq 124 ]
}

@test "a hung notification does not stall the watcher" {
  nf_drop_fixture benign "novel.zip"

  local stub="${HOME}/hanging-opencode"
  printf '#!/usr/bin/env bash\nsleep 60\n' > "$stub"
  chmod +x "$stub"

  NF_OPENCODE="$stub"
  NF_NOTIFY_ATTEMPTS=1
  NF_NOTIFY_TIMEOUT=1
  # shellcheck source=lib/watcher.sh
  source "${NF_REPO_ROOT}/lib/watcher.sh"

  run handle_drop "${NF_DROPZONE}/novel.zip"
  [ "$status" -eq 0 ]
  [ "$(nf_ready_jobs | wc -l)" -eq 1 ]

  local job
  job="$(nf_ready_jobs)"
  [ -f "${job}/notify.log" ]
  grep -q 'timed out' "${job}/notify.log"
  [ ! -e "${job}/.notify-output" ]
}

@test "killing intake mid-extraction leaves no directory in ready" {
  nf_drop_fixture slow "big novel.zip"

  local runner="${HOME}/run-intake.sh"
  cat > "$runner" <<RUNNER
#!/usr/bin/env bash
set -uo pipefail
export HOME="${HOME}"
export NF_NOVELS_DIR="${NF_NOVELS_DIR}"
export NF_DROPZONE="${NF_DROPZONE}"
export NF_FILE_SETTLE_INTERVAL=0
export NF_FILE_SETTLE_TIMEOUT=2
source "${NF_REPO_ROOT}/lib/platform.sh"
source "${NF_REPO_ROOT}/lib/notify.sh"
source "${NF_REPO_ROOT}/lib/intake.sh"
nf_resolve_paths
nf_intake_ensure_dirs
nf_process_drop "${NF_DROPZONE}/big novel.zip"
RUNNER
  chmod +x "$runner"

  "$runner" > "${HOME}/runner.log" 2>&1 &
  local pid=$!

  local partial=""
  local spins=0
  while kill -0 "$pid" 2> /dev/null && [ "$spins" -lt 20000 ]; do
    partial="$(find "$NF_INBOX_DIR" -mindepth 4 -type f -print -quit 2> /dev/null)"
    [ -n "$partial" ] && break
    spins=$((spins + 1))
  done

  kill -9 "$pid" 2> /dev/null || true
  wait "$pid" 2> /dev/null || true
  pkill -9 -f "$NF_INBOX_TMP_DIR" 2> /dev/null || true

  if [ -z "$partial" ]; then
    printf 'never observed partial extraction; runner log:\n%s\n' "$(cat "${HOME}/runner.log")" >&2
    return 1
  fi

  [ "$(nf_ready_jobs | wc -l)" -eq 0 ]
  [ -z "$(ls -A "$NF_INBOX_READY_DIR")" ]
}
