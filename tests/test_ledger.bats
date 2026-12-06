#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  # shellcheck source=lib/lifecycle.sh
  source "${NF_REPO_ROOT}/lib/lifecycle.sh"
  # shellcheck source=lib/ledger.sh
  source "${NF_REPO_ROOT}/lib/ledger.sh"

  NF_SERIES_DIR="${NF_NOVELS_DIR}/test-series"
  mkdir -p "$NF_SERIES_DIR"
  nf_ledger_init_series "$NF_SERIES_DIR"
}

teardown() {
  nf_sandbox_teardown
}

append_transition() {
  NF_LEDGER_DOCUMENT_PATH="$1"
  NF_LEDGER_CONTENT_HASH="$2"
  NF_LEDGER_PRIOR_STATE="$3"
  NF_LEDGER_NEW_STATE="$4"
  NF_LEDGER_ACTOR="author"
  NF_LEDGER_CONFIRMATION_REF="confirmation-1"
  NF_LEDGER_TRANSACTION_ID="promotion-1"
  NF_LEDGER_SOURCE_ARTEFACT="artefact-1"
  NF_LEDGER_SUPERSEDED_BY=""
  nf_ledger_append "$NF_SERIES_DIR"
}

@test "series ledger is tracked while forge scratch content is ignored" {
  git -C "$NF_SERIES_DIR" init -q
  mkdir -p "${NF_SERIES_DIR}/.forge/staging"
  touch "${NF_SERIES_DIR}/.forge/staging/scratch"

  run git -C "$NF_SERIES_DIR" check-ignore ".forge/staging/scratch"
  [ "$status" -eq 0 ]

  run git -C "$NF_SERIES_DIR" check-ignore ".forge/lifecycle.jsonl"
  [ "$status" -ne 0 ]
}

@test "a transition appends one complete lifecycle JSON line" {
  append_transition "book/manuscript/chapter-01.md" "abc123" "imported" "accepted"

  local ledger="${NF_SERIES_DIR}/.forge/lifecycle.jsonl"
  [ "$(wc -l < "$ledger")" -eq 1 ]
  [ "$(nf_manifest_field "$ledger" path)" = "book/manuscript/chapter-01.md" ]
  [ "$(nf_manifest_field "$ledger" content_hash)" = "abc123" ]
  [ "$(nf_manifest_field "$ledger" prior_state)" = "imported" ]
  [ "$(nf_manifest_field "$ledger" new_state)" = "accepted" ]
  [ "$(nf_manifest_field "$ledger" actor)" = "author" ]
  [ "$(nf_manifest_field "$ledger" confirmation_ref)" = "confirmation-1" ]
  [[ "$(nf_manifest_field "$ledger" timestamp)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]
}

@test "latest lookup returns the newest entry for one path" {
  append_transition "book/manuscript/chapter-01.md" "first" "imported" "proposed"
  append_transition "book/manuscript/chapter-02.md" "other" "imported" "accepted"
  append_transition "book/manuscript/chapter-01.md" "second" "proposed" "accepted"

  nf_ledger_latest_for_path "$NF_SERIES_DIR" "book/manuscript/chapter-01.md"

  [ "$NF_LEDGER_LATEST_HASH" = "second" ]
  [ "$NF_LEDGER_LATEST_PRIOR_STATE" = "proposed" ]
  [ "$NF_LEDGER_LATEST_STATE" = "accepted" ]
}

@test "append-only guard rejects a rewritten candidate without changing the ledger" {
  append_transition "book/manuscript/chapter-01.md" "first" "imported" "accepted"
  local ledger="${NF_SERIES_DIR}/.forge/lifecycle.jsonl"
  local before candidate
  before="$(nf_sha256 "$ledger")"
  candidate="${NF_TEST_TMP}/rewritten.jsonl"
  printf '%s\n' '{"path":"forged","new_state":"accepted"}' > "$candidate"

  run nf_ledger_assert_append_only "$NF_SERIES_DIR" "$candidate"

  [ "$status" -ne 0 ]
  [ "$(nf_sha256 "$ledger")" = "$before" ]
}

@test "reconciliation reports both disagreeing states and prefers neither" {
  append_transition "book/manuscript/chapter-01.md" "hash" "imported" "accepted"

  if nf_ledger_reconcile "$NF_SERIES_DIR" "book/manuscript/chapter-01.md" "proposed"; then
    false
  fi

  [ "$NF_LEDGER_FRONT_MATTER_STATE" = "proposed" ]
  [ "$NF_LEDGER_RECORDED_STATE" = "accepted" ]
  [ -z "$NF_LEDGER_RECONCILED_STATE" ]
  [[ "$NF_LEDGER_FAIL_DETAIL" == *"proposed"* ]]
  [[ "$NF_LEDGER_FAIL_DETAIL" == *"accepted"* ]]
}

@test "dangling supersession reports the affected document" {
  if nf_ledger_check_supersession "book/manuscript/chapter-01.md" "superseded" ""; then
    false
  fi

  [[ "$NF_LEDGER_FAIL_DETAIL" == *"book/manuscript/chapter-01.md"* ]]
}
