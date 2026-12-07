#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  # shellcheck source=lib/findings.sh
  source "${NF_REPO_ROOT}/lib/findings.sh"
  NF_FINDING_RULE_ID="prose.adverb"
  NF_FINDING_SEVERITY="warning"
  NF_FINDING_TARGET_PATH="series/book/manuscript/chapter-01.md"
  NF_FINDING_LOCATION="line 2"
  NF_FINDING_OBSERVED_TEXT="She moved quickly through the hall."
  NF_FINDING_PROPOSED_REPLACEMENT="She hurried through the hall."
  NF_FINDING_CANON_SOURCE="AI Prompt.md#no-adverbs"
}

teardown() {
  nf_sandbox_teardown
}

finding_ids_for_adverbs() {
  local source_file="$1"
  local line

  while IFS= read -r line; do
    case "$line" in
      *quickly*)
        nf_finding_derive_id "$NF_FINDING_TARGET_PATH" "$NF_FINDING_RULE_ID" "$line"
        printf '%s\n' "$NF_FINDING_ID"
        ;;
    esac
  done < "$source_file"
}

@test "finding identifiers ignore whitespace-only differences in matched text" {
  nf_finding_derive_id "$NF_FINDING_TARGET_PATH" "$NF_FINDING_RULE_ID" $'  She moved\tquickly.\n'
  local first="$NF_FINDING_ID"

  nf_finding_derive_id "$NF_FINDING_TARGET_PATH" "$NF_FINDING_RULE_ID" "She   moved quickly."

  [ "$NF_FINDING_ID" = "$first" ]
}

@test "an unrelated source edit does not change an existing finding identifier" {
  local chapter="${NF_TEST_TMP}/chapter.md"
  printf '%s\n' "Opening." "She moved quickly through the hall." > "$chapter"
  local before
  before="$(finding_ids_for_adverbs "$chapter")"

  printf '%s\n' "Unrelated new paragraph." "Opening." "She moved quickly through the hall." > "$chapter"
  local after
  after="$(finding_ids_for_adverbs "$chapter")"

  [ "$after" = "$before" ]
}

@test "two different matches of one rule in one file have different identifiers" {
  local chapter="${NF_TEST_TMP}/chapter.md"
  printf '%s\n' "She moved quickly through the hall." "He answered quickly from the door." > "$chapter"

  local ids
  ids="$(finding_ids_for_adverbs "$chapter")"

  [ "$(printf '%s\n' "$ids" | wc -l)" -eq 2 ]
  [ "$(printf '%s\n' "$ids" | sort -u | wc -l)" -eq 2 ]
}

@test "a corrected violation no longer emits its finding identifier" {
  local chapter="${NF_TEST_TMP}/chapter.md"
  printf '%s\n' "She moved quickly through the hall." > "$chapter"
  local before
  before="$(finding_ids_for_adverbs "$chapter")"

  printf '%s\n' "She hurried through the hall." > "$chapter"
  local after
  after="$(finding_ids_for_adverbs "$chapter")"

  [ -n "$before" ]
  [ -z "$after" ]
}

@test "the finding writer persists the complete proposal schema under staging" {
  local staging="${NF_NOVELS_DIR}/series/.forge/staging"

  nf_write_finding "$staging"

  [ -f "$NF_FINDING_PATH" ]
  [ "$(nf_manifest_field "$NF_FINDING_PATH" identifier)" = "$NF_FINDING_ID" ]
  [ "$(nf_manifest_field "$NF_FINDING_PATH" severity)" = "warning" ]
  [ "$(nf_manifest_field "$NF_FINDING_PATH" target_path)" = "$NF_FINDING_TARGET_PATH" ]
  [ "$(nf_manifest_field "$NF_FINDING_PATH" location)" = "line 2" ]
  [ "$(nf_manifest_field "$NF_FINDING_PATH" observed_text)" = "$NF_FINDING_OBSERVED_TEXT" ]
  [ "$(nf_manifest_field "$NF_FINDING_PATH" proposed_replacement)" = "$NF_FINDING_PROPOSED_REPLACEMENT" ]
  [ "$(nf_manifest_field "$NF_FINDING_PATH" canon_source)" = "$NF_FINDING_CANON_SOURCE" ]
  [ "$(nf_manifest_field "$NF_FINDING_PATH" status)" = "open" ]
}

@test "a finding without a proposed replacement omits that optional field" {
  local staging="${NF_NOVELS_DIR}/series/.forge/staging"
  NF_FINDING_PROPOSED_REPLACEMENT=""

  nf_write_finding "$staging"

  run python3 -c 'import json,sys; print("proposed_replacement" in json.load(open(sys.argv[1], encoding="utf-8")))' "$NF_FINDING_PATH"
  [ "$status" -eq 0 ]
  [ "$output" = "False" ]
}

@test "a finding containing invalid UTF-8 is rejected before JSON is written" {
  local staging="${NF_NOVELS_DIR}/series/.forge/staging"
  NF_FINDING_OBSERVED_TEXT=$'broken-\xe2'

  if nf_write_finding "$staging"; then
    false
  fi
  [ "$NF_FINDING_FAIL_REASON" = "invalid_utf8_field" ]
  [ ! -d "${staging}/findings" ]
}

@test "accepting a proposal records a resolved marker beside the staged finding" {
  local staging="${NF_NOVELS_DIR}/series/.forge/staging"
  nf_write_finding "$staging"
  local finding_id="$NF_FINDING_ID"

  nf_mark_finding_resolved "$staging" "$finding_id" "promotion-42"

  [ -f "$NF_FINDING_PATH" ]
  [ "$(nf_manifest_field "$NF_FINDING_PATH" identifier)" = "$finding_id" ]
  [ "$(nf_manifest_field "$NF_FINDING_PATH" status)" = "resolved" ]
  [ "$(nf_manifest_field "$NF_FINDING_PATH" resolution_reference)" = "promotion-42" ]
}
