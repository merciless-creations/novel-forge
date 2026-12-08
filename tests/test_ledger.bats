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

  append_transition "book/manuscript/chapter-01.md" "first" "imported" "accepted"
  run git -C "$NF_SERIES_DIR" check-ignore ".forge/lifecycle.seal"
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

@test "a transition containing invalid UTF-8 is rejected before the ledger changes" {
  local ledger="${NF_SERIES_DIR}/.forge/lifecycle.jsonl"
  local before
  before="$(nf_sha256 "$ledger")"

  if append_transition $'book/broken-\xe2.md' "abc123" "imported" "accepted"; then
    false
  fi
  [ "$NF_LEDGER_FAIL_REASON" = "invalid_utf8_field" ]
  [ "$(nf_sha256 "$ledger")" = "$before" ]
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

@test "appending seals the ledger beside it" {
  append_transition "book/manuscript/chapter-01.md" "first" "imported" "accepted"
  local seal="${NF_SERIES_DIR}/.forge/lifecycle.seal"
  local ledger="${NF_SERIES_DIR}/.forge/lifecycle.jsonl"

  [ -f "$seal" ]
  [ "$(nf_ledger_seal_field "$seal" size)" = "$(nf_file_size "$ledger")" ]
  [ "$(nf_ledger_seal_field "$seal" sha256)" = "$(nf_sha256 "$ledger")" ]
}

@test "a truncated ledger is refused rather than believed" {
  append_transition "book/manuscript/chapter-01.md" "first" "imported" "accepted"
  append_transition "book/manuscript/chapter-01.md" "second" "accepted" "superseded"
  local ledger="${NF_SERIES_DIR}/.forge/lifecycle.jsonl"
  head -n 1 "$ledger" > "${ledger}.cut" && mv "${ledger}.cut" "$ledger"

  run nf_ledger_latest_for_path "$NF_SERIES_DIR" "book/manuscript/chapter-01.md"
  [ "$status" -ne 0 ]

  nf_ledger_latest_for_path "$NF_SERIES_DIR" "book/manuscript/chapter-01.md" || true
  [ "$NF_LEDGER_FAIL_REASON" = "ledger_truncated" ]
}

@test "a rewrite that preserves the length is still detected" {
  append_transition "book/manuscript/chapter-01.md" "first" "imported" "accepted"
  local ledger="${NF_SERIES_DIR}/.forge/lifecycle.jsonl"
  local size_before content
  size_before="$(nf_file_size "$ledger")"
  content="$(cat "$ledger")"
  printf '%s\n' "${content/\"actor\":\"author\"/\"actor\":\"forger\"}" > "$ledger"
  [ "$(nf_file_size "$ledger")" -eq "$size_before" ]

  nf_ledger_latest_for_path "$NF_SERIES_DIR" "book/manuscript/chapter-01.md" || true
  [ "$NF_LEDGER_FAIL_REASON" = "ledger_rewritten" ]
}

@test "an appended record without a new seal is refused rather than returned" {
  append_transition "book/manuscript/chapter-01.md" "first" "imported" "accepted"
  local ledger="${NF_SERIES_DIR}/.forge/lifecycle.jsonl"
  printf '%s\n' '{"path":"book/manuscript/chapter-01.md","content_hash":"forged","prior_state":"accepted","new_state":"superseded","actor":"forger"}' >> "$ledger"

  if nf_ledger_latest_for_path "$NF_SERIES_DIR" "book/manuscript/chapter-01.md"; then
    false
  fi

  [ "$NF_LEDGER_FAIL_REASON" = "ledger_unsealed_append" ]
  [ -z "$NF_LEDGER_LATEST_JSON" ]
  [ -z "$NF_LEDGER_LATEST_HASH" ]
}

@test "a ledger whose seal was deleted is refused on read" {
  append_transition "book/manuscript/chapter-01.md" "first" "imported" "accepted"
  rm -f "${NF_SERIES_DIR}/.forge/lifecycle.seal"

  if nf_ledger_latest_for_path "$NF_SERIES_DIR" "book/manuscript/chapter-01.md"; then
    false
  fi

  [ "$NF_LEDGER_FAIL_REASON" = "seal_missing" ]
  [ ! -e "${NF_SERIES_DIR}/.forge/lifecycle.seal" ]
}

@test "a ledger whose seal was deleted refuses append without changing bytes" {
  append_transition "book/manuscript/chapter-01.md" "first" "imported" "accepted"
  local ledger="${NF_SERIES_DIR}/.forge/lifecycle.jsonl"
  local before
  before="$(nf_sha256 "$ledger")"
  rm -f "${NF_SERIES_DIR}/.forge/lifecycle.seal"

  if append_transition "book/manuscript/chapter-02.md" "second" "imported" "accepted"; then
    false
  fi

  [ "$NF_LEDGER_FAIL_REASON" = "seal_missing" ]
  [ "$(nf_sha256 "$ledger")" = "$before" ]
  [ ! -e "${NF_SERIES_DIR}/.forge/lifecycle.seal" ]
}

@test "a rewritten ledger refuses further appends and is left byte-identical" {
  append_transition "book/manuscript/chapter-01.md" "first" "imported" "accepted"
  local ledger="${NF_SERIES_DIR}/.forge/lifecycle.jsonl"
  printf '%s\n' '{"path":"forged","new_state":"accepted"}' > "$ledger"
  local tampered_hash
  tampered_hash="$(nf_sha256 "$ledger")"

  run append_transition "book/manuscript/chapter-02.md" "next" "imported" "accepted"
  [ "$status" -ne 0 ]
  [ "$(nf_sha256 "$ledger")" = "$tampered_hash" ]
}

@test "a restored ledger is readable once the restorer reseals it" {
  append_transition "book/manuscript/chapter-01.md" "first" "imported" "accepted"
  local ledger="${NF_SERIES_DIR}/.forge/lifecycle.jsonl"
  cp "$ledger" "${NF_TEST_TMP}/lifecycle.before"
  append_transition "book/manuscript/chapter-02.md" "second" "imported" "accepted"
  mv "${NF_TEST_TMP}/lifecycle.before" "$ledger"

  run nf_ledger_latest_for_path "$NF_SERIES_DIR" "book/manuscript/chapter-01.md"
  [ "$status" -ne 0 ]

  nf_ledger_write_seal "$NF_SERIES_DIR"
  nf_ledger_latest_for_path "$NF_SERIES_DIR" "book/manuscript/chapter-01.md"
  [ "$NF_LEDGER_LATEST_HASH" = "first" ]
}

@test "a legacy ledger is adopted only through the explicit adoption entry point" {
  local ledger="${NF_SERIES_DIR}/.forge/lifecycle.jsonl"
  printf '%s\n' '{"path":"legacy.md","content_hash":"old","prior_state":"imported","new_state":"accepted","actor":"migration"}' > "$ledger"
  rm -f "${NF_SERIES_DIR}/.forge/lifecycle.seal"

  nf_ledger_adopt_legacy_seal "$NF_SERIES_DIR"
  [ "$NF_LEDGER_SEAL_ADOPTED" = "true" ]
  [ -f "${NF_SERIES_DIR}/.forge/lifecycle.seal" ]

  nf_ledger_verify_integrity "$NF_SERIES_DIR"
  [ -z "$NF_LEDGER_SEAL_ADOPTED" ]
}

# ─── Content reconciliation (Task 9.1) ──────────────────────────────────────

write_accepted_document() {
  local rel="$1" body="$2" hash
  mkdir -p "$(dirname "${NF_SERIES_DIR}/${rel}")"
  printf '%s\n' "$body" > "${NF_SERIES_DIR}/${rel}"
  hash="$(nf_sha256 "${NF_SERIES_DIR}/${rel}")"
  append_transition "$rel" "$hash" "imported" "accepted"
}

@test "reconciliation passes a document whose content still matches the ledger" {
  write_accepted_document "book/manuscript/chapter-01.md" "the original line"

  nf_ledger_reconcile "$NF_SERIES_DIR" "book/manuscript/chapter-01.md" "accepted"

  [ "$NF_LEDGER_RECONCILED_STATE" = "accepted" ]
  [ "$NF_LEDGER_CURRENT_HASH" = "$NF_LEDGER_RECORDED_HASH" ]
}

@test "reconciliation catches a document altered in place while both states still agree" {
  write_accepted_document "book/manuscript/chapter-01.md" "the original line"
  printf '%s\n' "a line the author never wrote" >> "${NF_SERIES_DIR}/book/manuscript/chapter-01.md"

  if nf_ledger_reconcile "$NF_SERIES_DIR" "book/manuscript/chapter-01.md" "accepted"; then
    false
  fi

  # The states agree; only the bytes moved, which is the whole point.
  [ "$NF_LEDGER_FRONT_MATTER_STATE" = "accepted" ]
  [ "$NF_LEDGER_RECORDED_STATE" = "accepted" ]
  [ "$NF_LEDGER_FAIL_REASON" = "content_disagreement" ]
  [ -z "$NF_LEDGER_RECONCILED_STATE" ]
  [ "$NF_LEDGER_CURRENT_HASH" != "$NF_LEDGER_RECORDED_HASH" ]
}

@test "reconciliation reports a document the ledger accepted but that is no longer there" {
  write_accepted_document "book/manuscript/chapter-01.md" "the original line"
  rm -f "${NF_SERIES_DIR}/book/manuscript/chapter-01.md"

  if nf_ledger_reconcile "$NF_SERIES_DIR" "book/manuscript/chapter-01.md" "accepted"; then
    false
  fi

  [ "$NF_LEDGER_FAIL_REASON" = "document_missing" ]
}

@test "a state disagreement is still reported ahead of any content comparison" {
  write_accepted_document "book/manuscript/chapter-01.md" "the original line"
  printf '%s\n' "and an edit too" >> "${NF_SERIES_DIR}/book/manuscript/chapter-01.md"

  if nf_ledger_reconcile "$NF_SERIES_DIR" "book/manuscript/chapter-01.md" "proposed"; then
    false
  fi

  [ "$NF_LEDGER_FAIL_REASON" = "state_disagreement" ]
}
