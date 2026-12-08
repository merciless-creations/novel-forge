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
  mkdir -p "${NF_SERIES_DIR}/canon" "${NF_SERIES_DIR}/book/manuscript"
  printf '%s\n' 'name: Test Series' > "${NF_SERIES_DIR}/SERIES.yaml"
  nf_ledger_init_series "$NF_SERIES_DIR"

  NF_INSTALLED_CLI="${NF_TEST_TMP}/installed/novel-forge"
  mkdir -p "$(dirname "$NF_INSTALLED_CLI")"
  cp "${NF_REPO_ROOT}/bin/novel-forge" "$NF_INSTALLED_CLI"
  cp "${NF_REPO_ROOT}/lib/platform.sh" "${NF_REPO_ROOT}/lib/lifecycle.sh" \
    "${NF_REPO_ROOT}/lib/findings.sh" "${NF_REPO_ROOT}/lib/ledger.sh" \
    "${NF_REPO_ROOT}/lib/confirm.sh" "${NF_REPO_ROOT}/lib/promotion.sh" \
    "$(dirname "$NF_INSTALLED_CLI")/"
  chmod +x "$NF_INSTALLED_CLI"
}

teardown() {
  nf_sandbox_teardown
}

track_accepted_document() {
  local relative="$1" body="$2"

  printf '%s\n' '---' 'status: accepted' '---' "$body" > "${NF_SERIES_DIR}/${relative}"
  NF_LEDGER_DOCUMENT_PATH="$relative"
  NF_LEDGER_CONTENT_HASH="$(nf_sha256 "${NF_SERIES_DIR}/${relative}")"
  NF_LEDGER_PRIOR_STATE="proposed"
  NF_LEDGER_NEW_STATE="accepted"
  NF_LEDGER_ACTOR="author"
  NF_LEDGER_CONFIRMATION_REF="confirmation"
  NF_LEDGER_TRANSACTION_ID="promotion"
  NF_LEDGER_SOURCE_ARTEFACT="artefact"
  NF_LEDGER_SUPERSEDED_BY=""
  nf_ledger_append "$NF_SERIES_DIR"
}

@test "reconcile reports every tracked document when state and content agree" {
  track_accepted_document "canon/characters.md" "Character fact"
  track_accepted_document "book/manuscript/chapter-01.md" "Chapter text"
  nf_ledger_append_rejected "$NF_SERIES_DIR" ".forge/not-canon.md" "agent" "outside canon"

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" \
    "$NF_INSTALLED_CLI" reconcile test-series

  [ "$status" -eq 0 ]
  [[ "$output" == *"AGREEMENT canon/characters.md"* ]]
  [[ "$output" == *"AGREEMENT book/manuscript/chapter-01.md"* ]]
  [[ "$output" == *"2 tracked document(s), 2 agreement(s), 0 disagreement(s)"* ]]
  [[ "$output" != *".forge/not-canon.md reason="* ]]
}

@test "reconcile reports both hashes when accepted content drifts" {
  track_accepted_document "canon/characters.md" "Character fact"
  local recorded_hash="$NF_LEDGER_CONTENT_HASH"
  printf '%s\n' 'An author edit' >> "${NF_SERIES_DIR}/canon/characters.md"
  local current_hash
  current_hash="$(nf_sha256 "${NF_SERIES_DIR}/canon/characters.md")"

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" \
    "$NF_INSTALLED_CLI" reconcile "$NF_SERIES_DIR"

  [ "$status" -eq 0 ]
  [[ "$output" == *"DISAGREEMENT canon/characters.md reason=content_disagreement"* ]]
  [[ "$output" == *"recorded_hash=${recorded_hash} current_hash=${current_hash}"* ]]
  [[ "$output" == *"1 tracked document(s), 0 agreement(s), 1 disagreement(s)"* ]]
}
