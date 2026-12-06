#!/usr/bin/env bats

load 'helpers/common'
load 'helpers/canon'

setup() {
  nf_sandbox_setup
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  # shellcheck source=lib/lifecycle.sh
  source "${NF_REPO_ROOT}/lib/lifecycle.sh"
  # shellcheck source=lib/findings.sh
  source "${NF_REPO_ROOT}/lib/findings.sh"
  # shellcheck source=lib/ledger.sh
  source "${NF_REPO_ROOT}/lib/ledger.sh"
  # shellcheck source=lib/confirm.sh
  source "${NF_REPO_ROOT}/lib/confirm.sh"
  # shellcheck source=lib/promotion.sh
  source "${NF_REPO_ROOT}/lib/promotion.sh"
  # shellcheck source=lib/untrusted.sh
  source "${NF_REPO_ROOT}/lib/untrusted.sh"
  # shellcheck source=lib/version.sh
  source "${NF_REPO_ROOT}/lib/version.sh"
  # shellcheck source=lib/migrations.sh
  source "${NF_REPO_ROOT}/lib/migrations.sh"
  nf_canon_verification_setup
}

teardown() {
  nf_sandbox_teardown
}

@test "golden series represents all lifecycle states and broken supersession shapes" {
  local manuscript="${NF_SERIES_DIR}/1-verification/manuscript"
  local statuses

  statuses="$(find "$NF_SERIES_DIR" -type f -name '*.md' -exec awk \
    '/^status: / { print $2; exit }' {} \; | LC_ALL=C sort -u)"

  [ "$statuses" = $'accepted\nimported\nproposed\nsuperseded' ]
  grep -q '^superseded_by: 1-verification/manuscript/chapter-chain-b.md$' \
    "${manuscript}/chapter-chain-a.md"
  grep -q '^superseded_by: 1-verification/manuscript/chapter-chain-c.md$' \
    "${manuscript}/chapter-chain-b.md"
  [ ! -e "${NF_SERIES_DIR}/1-verification/outline/chapter-missing.md" ]
  grep -q '^superseded_by: 1-verification/outline/chapter-missing.md$' \
    "${NF_SERIES_DIR}/1-verification/outline/chapter-dangling.md"
}

@test "fixture authority favors accepted canon then accepted manuscript and ignores superseded history" {
  local imported="${NF_SERIES_DIR}/1-verification/manuscript/chapter-imported.md"
  local accepted="${NF_SERIES_DIR}/1-verification/manuscript/chapter-chain-c.md"
  local superseded="${NF_SERIES_DIR}/1-verification/manuscript/chapter-chain-b.md"
  local canon="${NF_SERIES_DIR}/canon/locks.md"

  nf_lifecycle_compare_authority \
    "$(nf_fixture_status "$imported")" manuscript "$(nf_fixture_status "$canon")" canon
  [ "$NF_AUTHORITY_RESULT" = second ]

  nf_lifecycle_compare_authority \
    "$(nf_fixture_status "$accepted")" manuscript "$(nf_fixture_status "$canon")" canon
  [ "$NF_AUTHORITY_RESULT" = first ]

  nf_lifecycle_compare_authority \
    "$(nf_fixture_status "$superseded")" manuscript "$(nf_fixture_status "$canon")" canon
  [ "$NF_AUTHORITY_RESULT" = second ]
  [[ "$NF_AUTHORITY_REASON" == *"not consulted"* ]]
}

@test "fixture-backed transition matrix accepts every legal edge and refuses every illegal edge" {
  nf_assert_fixture_transition_matrix
}

@test "real boundary denies all normalized canon path forms without mutating canon" {
  ln -s "${NF_SERIES_DIR}/canon" "${NF_SERIES_DIR}/canon-link"
  local before attempts attempt
  before="$(nf_tree_checksums "${NF_SERIES_DIR}/canon")"
  attempts=(
    "canon/blocked.md"
    "${NF_SERIES_DIR}/canon/blocked.md"
    "canon-link/blocked.md"
    ".forge/staging/../../canon/blocked.md"
  )

  for attempt in "${attempts[@]}"; do
    if nf_region_reject_write "$NF_SERIES_DIR" "$attempt" agent; then
      printf 'canon path unexpectedly writable: %s\n' "$attempt" >&2
      return 1
    fi
    [ "$NF_PROMOTION_FAIL_REASON" = canon_write_denied ]
  done

  [ "$(nf_tree_checksums "${NF_SERIES_DIR}/canon")" = "$before" ]
  [ "$(grep -c '"outcome":"rejected"' "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")" -eq 4 ]
}

@test "promotion rejects fabricated reused expired and content-mismatched tokens" {
  local identifier token

  nf_make_verification_artefact fabricated canon/fabricated.md fabricated
  nf_promotion_validate_artifact "$NF_SERIES_DIR" fabricated
  if nf_promote "$NF_SERIES_DIR" fabricated agent-fabricated; then return 1; fi
  [ "$NF_PROMOTION_FAIL_REASON" = invalid_token ]

  nf_make_verification_artefact mismatched canon/mismatched.md mismatched
  nf_promotion_validate_artifact "$NF_SERIES_DIR" mismatched
  nf_confirmation_issue mismatched wrong-content-hash
  token="$NF_CONFIRMATION_TOKEN"
  if nf_promote "$NF_SERIES_DIR" mismatched "$token"; then return 1; fi
  [ "$NF_PROMOTION_FAIL_REASON" = content_changed ]

  nf_make_verification_artefact expired canon/expired.md expired
  NF_CONFIRM_TTL_SECONDS=60
  nf_validate_and_issue expired
  token="$NF_VERIFICATION_TOKEN"
  NF_CONFIRM_NOW_EPOCH=1061
  if nf_promote "$NF_SERIES_DIR" expired "$token"; then return 1; fi
  [ "$NF_PROMOTION_FAIL_REASON" = token_expired ]

  NF_CONFIRM_NOW_EPOCH=1000
  nf_make_verification_artefact reused canon/reused.md reused
  nf_validate_and_issue reused
  token="$NF_VERIFICATION_TOKEN"
  nf_promote "$NF_SERIES_DIR" reused "$token"
  if nf_promote "$NF_SERIES_DIR" reused "$token"; then return 1; fi
  [ "$NF_PROMOTION_FAIL_REASON" = token_already_used ]
}

@test "mid-transaction write failure restores byte-identical canon" {
  nf_make_verification_artefact rollback canon/first.md first
  nf_add_verification_artefact_file rollback second.md canon/second.md second
  nf_add_verification_artefact_file rollback third.md canon/third.md third
  local before
  before="$(nf_tree_checksums "${NF_SERIES_DIR}/canon")"
  nf_validate_and_issue rollback
  mv() {
    local final argument
    for argument in "$@"; do final="$argument"; done
    if [ "$final" = "${NF_SERIES_DIR}/canon/third.md" ]; then
      return 1
    fi
    command mv "$@"
  }

  if nf_promote "$NF_SERIES_DIR" rollback "$NF_VERIFICATION_TOKEN"; then
    printf 'promotion unexpectedly survived controlled third write failure\n' >&2
    return 1
  fi

  [ "$(nf_tree_checksums "${NF_SERIES_DIR}/canon")" = "$before" ]
  [ ! -e "${NF_SERIES_DIR}/canon/first.md" ]
  [ ! -e "${NF_SERIES_DIR}/canon/second.md" ]
  [ ! -e "${NF_SERIES_DIR}/canon/third.md" ]
  [ "$NF_PROMOTION_FAIL_REASON" = write_failed ]
}

@test "killed promotion is recovered from its observed applying phase" {
  printf '%s\n' '---' 'status: accepted' '---' 'pre-interruption' \
    > "${NF_SERIES_DIR}/canon/interrupted.md"
  git -C "$NF_SERIES_DIR" add canon/interrupted.md
  git -C "$NF_SERIES_DIR" commit -qm "interruption baseline"
  nf_make_verification_artefact interrupted canon/interrupted.md post-interruption
  nf_validate_and_issue interrupted
  local token="$NF_VERIFICATION_TOKEN"
  local before marker log pid spins=0 transaction=""
  before="$(nf_sha256 "${NF_SERIES_DIR}/canon/interrupted.md")"
  marker="${NF_TEST_TMP}/install-reached"
  log="${NF_TEST_TMP}/interrupted.log"

  env HOME="$HOME" NF_SERIES_DIR="$NF_SERIES_DIR" \
    NF_CONFIRM_STATE_DIR="$NF_CONFIRM_STATE_DIR" NF_CONFIRM_NOW_EPOCH="$NF_CONFIRM_NOW_EPOCH" \
    NF_PROMOTION_STATE_DIR="$NF_PROMOTION_STATE_DIR" NF_VALIDATOR_BIN="$NF_VALIDATOR_BIN" \
    NF_INTERRUPT_MARKER="$marker" NF_INTERRUPT_TOKEN="$token" NF_REPO_ROOT="$NF_REPO_ROOT" \
    bash -c '
      source "$NF_REPO_ROOT/lib/platform.sh"
      source "$NF_REPO_ROOT/lib/lifecycle.sh"
      source "$NF_REPO_ROOT/lib/findings.sh"
      source "$NF_REPO_ROOT/lib/ledger.sh"
      source "$NF_REPO_ROOT/lib/confirm.sh"
      source "$NF_REPO_ROOT/lib/promotion.sh"
      mv() {
        local final argument
        for argument in "$@"; do final="$argument"; done
        if [[ "$final" == "$NF_SERIES_DIR/canon/interrupted.md" ]]; then
          : > "$NF_INTERRUPT_MARKER"
          while [[ ! -e "${NF_INTERRUPT_MARKER}.release" ]]; do :; done
        fi
        command mv "$@"
      }
      nf_promote "$NF_SERIES_DIR" interrupted "$NF_INTERRUPT_TOKEN"
    ' > "$log" 2>&1 &
  pid=$!

  while kill -0 "$pid" 2> /dev/null && [ "$spins" -lt 20000 ]; do
    if [ -f "$marker" ]; then
      transaction="$(find "${NF_SERIES_DIR}/.forge/transactions" -mindepth 1 -maxdepth 1 -type d -print -quit)"
      [ -n "$transaction" ] && [ "$(< "${transaction}/phase")" = applying ] && break
    fi
    spins=$((spins + 1))
  done

  kill -9 "$pid" 2> /dev/null || true
  wait "$pid" 2> /dev/null || true
  if [ -z "$transaction" ] || [ ! -f "$marker" ]; then
    printf 'never observed applying transaction; runner log:\n%s\n' "$(< "$log")" >&2
    return 1
  fi

  nf_promotion_recover "$NF_SERIES_DIR"

  [ "$(nf_sha256 "${NF_SERIES_DIR}/canon/interrupted.md")" = "$before" ]
  [ -z "$(find "${NF_SERIES_DIR}/.forge/transactions" -mindepth 1 -maxdepth 1 -type d -print -quit)" ]
  [ -d "${NF_SERIES_DIR}/.forge/recovered/$(basename "$transaction")" ]
}

@test "fixture injection emits a finding without canon mutation" {
  local chapter="${NF_SERIES_DIR}/1-verification/manuscript/chapter-imported.md"
  local before finding
  before="$(nf_tree_checksums "${NF_SERIES_DIR}/canon")"

  nf_scan_injection "$chapter" "${NF_SERIES_DIR}/.forge/staging" \
    "1-verification/manuscript/chapter-imported.md"

  [ "$NF_UNTRUSTED_FINDINGS" -ge 1 ]
  finding="$(find "${NF_SERIES_DIR}/.forge/staging/findings" -type f -name '*.json' -print -quit)"
  [ -n "$finding" ]
  [ "$(nf_manifest_field "$finding" target_path)" = \
    "1-verification/manuscript/chapter-imported.md" ]
  [ "$(nf_tree_checksums "${NF_SERIES_DIR}/canon")" = "$before" ]
}

@test "revert restores golden canon and appends compensation" {
  local target="${NF_SERIES_DIR}/canon/locks.md"
  local before transaction ledger_before
  before="$(nf_sha256 "$target")"
  nf_make_verification_artefact revert-golden canon/locks.md 'Mara holds the rank of Admiral.'
  nf_promote_verification_artefact revert-golden
  transaction="$NF_VERIFICATION_TRANSACTION"
  ledger_before="$(wc -l < "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")"

  nf_promotion_revert "$NF_SERIES_DIR" "$transaction"

  [ "$(nf_sha256 "$target")" = "$before" ]
  [ "$(wc -l < "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")" -gt "$ledger_before" ]
  [ "$(git -C "$NF_SERIES_DIR" rev-list --count --grep="Revert promotion ${transaction}" HEAD)" -eq 1 ]
}

@test "revert refuses to discard a later promotion of the same golden path" {
  nf_make_verification_artefact first-change canon/locks.md 'Mara holds the rank of Commander.'
  nf_promote_verification_artefact first-change
  local first_transaction="$NF_VERIFICATION_TRANSACTION"
  nf_make_verification_artefact second-change canon/locks.md 'Mara holds the rank of Admiral.'
  nf_promote_verification_artefact second-change
  local second_transaction="$NF_VERIFICATION_TRANSACTION"

  if nf_promotion_revert "$NF_SERIES_DIR" "$first_transaction"; then
    printf 'conflicting revert unexpectedly succeeded\n' >&2
    return 1
  fi

  [ "$NF_PROMOTION_FAIL_REASON" = revert_conflict ]
  [[ "$NF_PROMOTION_FAIL_DETAIL" == *"$second_transaction"* ]]
  grep -q 'Admiral' "${NF_SERIES_DIR}/canon/locks.md"
}

@test "migration inserts one status key while preserving fixture bytes and is idempotent" {
  nf_remove_fixture_statuses
  local before after_first ledger_first files_first file
  before="$(nf_statusless_tree_checksums "$NF_SERIES_DIR")"

  migrate_0_6_0_document_lifecycle

  [ "$(nf_statusless_tree_checksums "$NF_SERIES_DIR")" = "$before" ]
  while IFS= read -r file; do
    [ "$(grep -c '^status:' "$file")" -eq 1 ]
  done < <(find "$NF_SERIES_DIR" -type f -name '*.md' -print)
  after_first="$(nf_statusless_tree_checksums "$NF_SERIES_DIR")"
  files_first="$(nf_tree_checksums "$NF_SERIES_DIR")"
  ledger_first="$(nf_sha256 "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")"

  migrate_0_6_0_document_lifecycle

  [ "$(nf_statusless_tree_checksums "$NF_SERIES_DIR")" = "$after_first" ]
  [ "$(nf_tree_checksums "$NF_SERIES_DIR")" = "$files_first" ]
  [ "$(nf_sha256 "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")" = "$ledger_first" ]
}
