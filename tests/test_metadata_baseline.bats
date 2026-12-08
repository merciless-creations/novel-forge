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
  touch "$file"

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
