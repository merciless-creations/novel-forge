#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  # shellcheck source=lib/metadata.sh
  source "${NF_REPO_ROOT}/lib/metadata.sh"

  NF_WORK="${NF_TEST_TMP}/work"
  NF_BASELINE="${NF_TEST_TMP}/state/metadata-baseline.jsonl"
  mkdir -p "$NF_WORK"
}

teardown() {
  nf_sandbox_teardown
}

# A bare `! cmd` line is invisible to bats' errexit-based failure detection:
# bash explicitly exempts a `!`-negated command from triggering `set -e`,
# so a failing negation here would silently let the test keep running and
# report ok regardless of what the negated command actually found. Route
# every "this must not be present" check through `run` and an explicit
# status check instead.
assert_baseline_lacks() {
  local needle="$1"
  run grep -qF "$needle" "$NF_BASELINE"
  [ "$status" -ne 0 ]
}

baseline_entry_for() {
  local decoded_target="$1"
  local line
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    nf_metadata_read_entry "$line" || continue
    if [[ "$NF_METADATA_READ_DECODED_PATH" == "$decoded_target" ]]; then
      printf '%s\n' "$line"
      return 0
    fi
  done < "$NF_BASELINE"
  return 1
}

# ─── Schema and on-disk format (Task 11.2) ──────────────────────────────────

@test "a captured regular file records owner, group, mode, type, and a timestamp" {
  local file="${NF_WORK}/chapter-01.md"
  printf 'hello' > "$file"
  chmod 640 "$file"

  run nf_metadata_capture_paths "$NF_BASELINE" "$file"
  [ "$status" -eq 0 ]
  [ -f "$NF_BASELINE" ]
  [ "$(wc -l < "$NF_BASELINE")" -eq 1 ]

  local line
  line="$(< "$NF_BASELINE")"
  echo "$line" | jq -e . > /dev/null

  nf_metadata_read_entry "$line"
  [ "$NF_METADATA_READ_DECODED_PATH" = "$file" ]
  [ "$NF_METADATA_READ_TYPE" = "regular" ]
  [ "$NF_METADATA_READ_MODE" = "640" ]
  [ "$NF_METADATA_READ_OWNER_UID" = "$(id -u)" ]
  [ "$NF_METADATA_READ_OWNER_GID" = "$(id -g)" ]
  [ -n "$NF_METADATA_READ_CAPTURED_AT" ]
}

@test "a captured directory and a captured symlink are typed distinctly" {
  local dir="${NF_WORK}/a-dir"
  local link="${NF_WORK}/a-link"
  mkdir "$dir"
  ln -s "$dir" "$link"

  nf_metadata_capture_paths "$NF_BASELINE" "$dir" "$link"

  nf_metadata_read_entry "$(baseline_entry_for "$dir")"
  [ "$NF_METADATA_READ_TYPE" = "directory" ]

  nf_metadata_read_entry "$(baseline_entry_for "$link")"
  [ "$NF_METADATA_READ_TYPE" = "symlink" ]
}

# ─── Path encoding round-trips exactly (Task 11.3) ──────────────────────────

@test "an ASCII path round-trips through the utf8 encoding" {
  local file="${NF_WORK}/chapter-01-arrival.md"
  touch "$file"

  nf_metadata_capture_paths "$NF_BASELINE" "$file"
  nf_metadata_read_entry "$(baseline_entry_for "$file")"

  [ "$NF_METADATA_READ_PATH_ENCODING" = "utf8" ]
  [ "$NF_METADATA_READ_DECODED_PATH" = "$file" ]
}

@test "a valid multibyte UTF-8 path round-trips through the utf8 encoding" {
  local file="${NF_WORK}/chapitre-été.md"
  touch "$file"

  nf_metadata_capture_paths "$NF_BASELINE" "$file"
  nf_metadata_read_entry "$(baseline_entry_for "$file")"

  [ "$NF_METADATA_READ_PATH_ENCODING" = "utf8" ]
  [ "$NF_METADATA_READ_DECODED_PATH" = "$file" ]
}

@test "a filename with invalid UTF-8 bytes round-trips byte-for-byte through the hex encoding" {
  local file
  file="$(printf '%s/chapter-\xe9-draft.md' "$NF_WORK")"
  # APFS enforces UTF-8 filenames, so this name cannot be created there at
  # all and the case is unreachable rather than unverified. Linux ext4 takes
  # arbitrary bytes and exercises the encoding fully.
  if ! touch "$file" 2> /dev/null; then
    skip "this filesystem refuses a filename that is not valid UTF-8"
  fi

  run nf_metadata_capture_paths "$NF_BASELINE" "$file"
  [ "$status" -eq 0 ]

  local line
  line="$(< "$NF_BASELINE")"
  nf_metadata_read_entry "$line"
  [ "$NF_METADATA_READ_PATH_ENCODING" = "hex" ]
  [ "$NF_METADATA_READ_DECODED_PATH" = "$file" ]
  echo "$line" | jq -e . > /dev/null
}

# ─── Atomic capture (Task 11.4) ──────────────────────────────────────────────

@test "capturing a second path preserves the first path's record" {
  local file1="${NF_WORK}/one.md"
  local file2="${NF_WORK}/two.md"
  touch "$file1" "$file2"

  nf_metadata_capture_paths "$NF_BASELINE" "$file1"
  nf_metadata_capture_paths "$NF_BASELINE" "$file2"

  [ "$(wc -l < "$NF_BASELINE")" -eq 2 ]
  baseline_entry_for "$file1" > /dev/null
  baseline_entry_for "$file2" > /dev/null
}

@test "re-capturing the same path replaces its record instead of duplicating it" {
  local file="${NF_WORK}/one.md"
  touch "$file"
  chmod 644 "$file"
  nf_metadata_capture_paths "$NF_BASELINE" "$file"

  chmod 600 "$file"
  nf_metadata_capture_paths "$NF_BASELINE" "$file"

  [ "$(wc -l < "$NF_BASELINE")" -eq 1 ]
  nf_metadata_read_entry "$(baseline_entry_for "$file")"
  [ "$NF_METADATA_READ_MODE" = "600" ]
}

@test "a failure during the rename leaves the prior baseline completely unchanged" {
  local file1="${NF_WORK}/one.md"
  local file2="${NF_WORK}/two.md"
  touch "$file1" "$file2"
  nf_metadata_capture_paths "$NF_BASELINE" "$file1"

  local before
  before="$(< "$NF_BASELINE")"

  # Simulates a crash in the exact window atomic capture exists to close:
  # the new, complete content has already been written to a temporary file,
  # and only the rename that publishes it is interrupted.
  # shellcheck disable=SC2329
  mv() { return 1; }

  run nf_metadata_capture_paths "$NF_BASELINE" "$file2"
  [ "$status" -ne 0 ]

  unset -f mv
  local after
  after="$(< "$NF_BASELINE")"
  [ "$before" = "$after" ]
  [ "$(wc -l < "$NF_BASELINE")" -eq 1 ]
}

# ─── Symlink safety: capture never follows, never redirects (hard requirement) ──

@test "a symlink planted in a captured tree is recorded as a symlink and its target is never captured" {
  local outside="${NF_TEST_TMP}/outside"
  local staging="${NF_WORK}/staging"
  mkdir -p "$outside" "$staging"
  printf 'secret' > "${outside}/secret.txt"
  chmod 731 "${outside}/secret.txt"
  ln -s "$outside" "${staging}/escape"
  touch "${staging}/own-file.md"

  run nf_metadata_capture_tree "$NF_BASELINE" "$staging"
  [ "$status" -eq 0 ]

  # The symlink itself is captured, as a symlink, under its own path.
  nf_metadata_read_entry "$(baseline_entry_for "${staging}/escape")"
  [ "$NF_METADATA_READ_TYPE" = "symlink" ]

  # Nothing the symlink points at is reachable in the baseline at all: not
  # by the real path through the link, and not by the real path to the
  # directory or file it escapes to. A capture that followed the link would
  # have recorded outside/secret.txt's distinctive 731 mode under one of
  # these names.
  assert_baseline_lacks "${staging}/escape/secret.txt"
  assert_baseline_lacks "${outside}/secret.txt"
  assert_baseline_lacks '"mode":"731"'

  # The tree's own, legitimate content is still captured normally.
  baseline_entry_for "${staging}/own-file.md" > /dev/null
  baseline_entry_for "$staging" > /dev/null
}

@test "a symlinked directory inside a captured tree is not descended into" {
  local outside="${NF_TEST_TMP}/outside-dir-target"
  local staging="${NF_WORK}/staging2"
  mkdir -p "${outside}/nested" "$staging"
  touch "${outside}/nested/deep-file.md"
  ln -s "$outside" "${staging}/link-to-dir"

  nf_metadata_capture_tree "$NF_BASELINE" "$staging"

  assert_baseline_lacks "${outside}/nested/deep-file.md"
  assert_baseline_lacks "${staging}/link-to-dir/nested"
  nf_metadata_read_entry "$(baseline_entry_for "${staging}/link-to-dir")"
  [ "$NF_METADATA_READ_TYPE" = "symlink" ]
}

# ─── Integrity (Task 11.5) ──────────────────────────────────────────────────

@test "a capture seals the baseline with its size, digest and record count" {
  mkdir -p "${NF_WORK}/tree"
  printf 'a\n' > "${NF_WORK}/tree/one.md"
  printf 'b\n' > "${NF_WORK}/tree/two.md"

  run nf_metadata_capture_tree "$NF_BASELINE" "${NF_WORK}/tree"
  [ "$status" -eq 0 ]

  run nf_metadata_verify_integrity "$NF_BASELINE"
  [ "$status" -eq 0 ]

  local seal="${NF_BASELINE}.seal"
  [ -f "$seal" ]
  [ "$(nf_metadata_seal_field "$seal" entries)" = "$(grep -c '^.' "$NF_BASELINE")" ]
  [ "$(nf_metadata_seal_field "$seal" bytes)" = "$(nf_file_size "$NF_BASELINE")" ]
  [ "$(nf_metadata_seal_field "$seal" sha256)" = "$(nf_sha256 "$NF_BASELINE")" ]
}

@test "a baseline that lost its last record is refused as truncated" {
  mkdir -p "${NF_WORK}/tree"
  printf 'a\n' > "${NF_WORK}/tree/one.md"
  printf 'b\n' > "${NF_WORK}/tree/two.md"
  nf_metadata_capture_tree "$NF_BASELINE" "${NF_WORK}/tree"

  # Every surviving line still parses, which is exactly why a reader that
  # did not check the seal would restore the part it can see.
  local kept
  kept="$(sed '$d' "$NF_BASELINE")"
  printf '%s\n' "$kept" > "$NF_BASELINE"

  run nf_metadata_verify_integrity "$NF_BASELINE"
  [ "$status" -ne 0 ]
  nf_metadata_verify_integrity "$NF_BASELINE" || true
  [ "$NF_METADATA_FAIL_REASON" = "baseline_truncated" ]
}

@test "a baseline edited without changing its length is refused as corrupted" {
  mkdir -p "${NF_WORK}/tree"
  printf 'a\n' > "${NF_WORK}/tree/one.md"
  nf_metadata_capture_tree "$NF_BASELINE" "${NF_WORK}/tree"

  local before after
  before="$(nf_file_size "$NF_BASELINE")"
  sed 's/"type":"regular"/"type":"symlink"/' "$NF_BASELINE" > "${NF_BASELINE}.edited"
  mv "${NF_BASELINE}.edited" "$NF_BASELINE"
  after="$(nf_file_size "$NF_BASELINE")"
  [ "$before" = "$after" ]

  run nf_metadata_verify_integrity "$NF_BASELINE"
  [ "$status" -ne 0 ]
  nf_metadata_verify_integrity "$NF_BASELINE" || true
  [ "$NF_METADATA_FAIL_REASON" = "baseline_corrupted" ]
}

@test "a baseline with no integrity record beside it is refused" {
  mkdir -p "${NF_WORK}/tree"
  printf 'a\n' > "${NF_WORK}/tree/one.md"
  nf_metadata_capture_tree "$NF_BASELINE" "${NF_WORK}/tree"
  rm -f "${NF_BASELINE}.seal"

  run nf_metadata_verify_integrity "$NF_BASELINE"
  [ "$status" -ne 0 ]
  nf_metadata_verify_integrity "$NF_BASELINE" || true
  [ "$NF_METADATA_FAIL_REASON" = "seal_missing" ]
}

# ─── Resume state (Task 11.6) ───────────────────────────────────────────────

@test "a completed capture is reported complete and an interrupted one is not" {
  mkdir -p "${NF_WORK}/tree"
  printf 'a\n' > "${NF_WORK}/tree/one.md"

  nf_metadata_capture_tree "$NF_BASELINE" "${NF_WORK}/tree"
  run nf_metadata_capture_is_complete "$NF_BASELINE"
  [ "$status" -eq 0 ]

  nf_metadata_write_seal "$NF_BASELINE" false
  run nf_metadata_capture_is_complete "$NF_BASELINE"
  [ "$status" -ne 0 ]
}

@test "a resumed capture keeps what a converted path looked like before conversion" {
  mkdir -p "${NF_WORK}/tree"
  printf 'a\n' > "${NF_WORK}/tree/one.md"
  printf 'b\n' > "${NF_WORK}/tree/two.md"
  chmod 644 "${NF_WORK}/tree/one.md"

  nf_metadata_capture_tree "$NF_BASELINE" "${NF_WORK}/tree"
  local recorded
  recorded="$(grep -F "${NF_WORK}/tree/one.md" "$NF_BASELINE")"
  nf_metadata_read_entry "$recorded"
  [ "$NF_METADATA_READ_MODE" = "644" ]

  # Stand in for the conversion step having already changed this path.
  chmod 600 "${NF_WORK}/tree/one.md"

  NF_METADATA_CAPTURE_MODE=resume nf_metadata_capture_tree "$NF_BASELINE" "${NF_WORK}/tree"
  [ "$NF_METADATA_RESUMED_COUNT" -gt 0 ]

  recorded="$(grep -F "${NF_WORK}/tree/one.md" "$NF_BASELINE")"
  nf_metadata_read_entry "$recorded"
  [ "$NF_METADATA_READ_MODE" = "644" ]
}

@test "a default capture replaces a record rather than resuming past it" {
  mkdir -p "${NF_WORK}/tree"
  printf 'a\n' > "${NF_WORK}/tree/one.md"
  chmod 644 "${NF_WORK}/tree/one.md"
  nf_metadata_capture_tree "$NF_BASELINE" "${NF_WORK}/tree"

  chmod 600 "${NF_WORK}/tree/one.md"
  nf_metadata_capture_tree "$NF_BASELINE" "${NF_WORK}/tree"

  [ "$(grep -cF "${NF_WORK}/tree/one.md" "$NF_BASELINE")" -eq 1 ]
  local recorded
  recorded="$(grep -F "${NF_WORK}/tree/one.md" "$NF_BASELINE")"
  nf_metadata_read_entry "$recorded"
  [ "$NF_METADATA_READ_MODE" = "600" ]
}

@test "a capture interrupted mid-walk keeps the batches it committed" {
  mkdir -p "${NF_WORK}/tree"
  local i
  for i in 1 2 3 4 5 6 7 8 9; do
    printf 'x\n' > "${NF_WORK}/tree/file-${i}.md"
  done

  NF_METADATA_COMMIT_BATCH=2
  nf_metadata_capture_tree "$NF_BASELINE" "${NF_WORK}/tree"
  local full
  full="$(grep -c '^.' "$NF_BASELINE")"

  # Rewind to a partial, honestly-sealed baseline, the shape an interrupted
  # batched walk leaves behind.
  head -n 3 "$NF_BASELINE" > "${NF_BASELINE}.partial"
  mv "${NF_BASELINE}.partial" "$NF_BASELINE"
  nf_metadata_write_seal "$NF_BASELINE" false
  [ "$(grep -c '^.' "$NF_BASELINE")" -eq 3 ]

  NF_METADATA_CAPTURE_MODE=resume nf_metadata_capture_tree "$NF_BASELINE" "${NF_WORK}/tree"
  [ "$NF_METADATA_RESUMED_COUNT" -eq 3 ]
  [ "$(grep -c '^.' "$NF_BASELINE")" -eq "$full" ]
  run nf_metadata_verify_integrity "$NF_BASELINE"
  [ "$status" -eq 0 ]
  run nf_metadata_capture_is_complete "$NF_BASELINE"
  [ "$status" -eq 0 ]
}

# ─── Record schema compatibility (Task 11.8) ────────────────────────────────

@test "a record from a newer framework is refused rather than read with fields dropped" {
  local newer
  newer='{"schema":99,"path":"/tmp/x","path_encoding":"utf8","type":"regular","owner_uid":"0","owner_user":"root","owner_gid":"0","owner_group":"root","mode":"644","acl":"","captured_at":"2026-01-01T00:00:00Z"}'

  run nf_metadata_read_entry "$newer"
  [ "$status" -ne 0 ]
  nf_metadata_upgrade_entry "$newer" || true
  [ "$NF_METADATA_FAIL_REASON" = "baseline_schema_unsupported" ]
}

@test "a record in an older format is brought forward and read" {
  local older
  older='{"schema":0,"path":"/tmp/x","path_encoding":"utf8","type":"regular","owner_uid":"0","owner_gid":"0","mode":"644","acl":"","captured_at":"2026-01-01T00:00:00Z"}'

  run nf_metadata_read_entry "$older"
  [ "$status" -eq 0 ]

  nf_metadata_read_entry "$older"
  [ "$NF_METADATA_READ_DECODED_PATH" = "/tmp/x" ]
  [ "$NF_METADATA_READ_MODE" = "644" ]
  [ "$NF_METADATA_READ_OWNER_UID" = "0" ]
  [ "$NF_METADATA_READ_OWNER_USER" = "" ]
}

@test "a record whose schema no rule reaches is refused by name" {
  local orphan
  orphan='{"schema":"nonsense","path":"/tmp/x","path_encoding":"utf8","type":"regular","owner_uid":"0","owner_gid":"0","mode":"644","acl":"","captured_at":"2026-01-01T00:00:00Z"}'

  run nf_metadata_upgrade_entry "$orphan"
  [ "$status" -ne 0 ]
  nf_metadata_upgrade_entry "$orphan" || true
  [ "$NF_METADATA_FAIL_REASON" = "baseline_schema_unknown" ]
}

@test "the macOS ACL read asks for the directory itself and drops the display index" {
  local fake_bin="${NF_TEST_TMP}/bin"
  local argv="${NF_TEST_TMP}/ls-argv"
  mkdir -p "$fake_bin"
  cat > "${fake_bin}/ls" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" > "$argv"
cat <<'OUT'
drwxr-xr-x+ 2 author staff 64 Jan  1 00:00 canon
 0: user:novel-forge-agent allow read,search
 1: group:everyone deny delete
OUT
STUB
  chmod +x "${fake_bin}/ls"

  run env PATH="${fake_bin}:${PATH}" NF_REPO_ROOT="$NF_REPO_ROOT" bash -c '
    set --
    source "${NF_REPO_ROOT}/lib/platform.sh"
    NF_OS=macos
    nf_acl_text /some/canon
  '

  [ "$status" -eq 0 ]
  [[ "$(cat "$argv")" == *-lde* ]]
  [[ "$output" == *"user:novel-forge-agent allow read,search"* ]]
  [[ "$output" != *"0:"* ]]
  [[ "$output" != *"drwxr-xr-x"* ]]
}
