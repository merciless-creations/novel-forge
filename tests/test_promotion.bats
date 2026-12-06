#!/usr/bin/env bats

load 'helpers/common'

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

  NF_SERIES_DIR="${NF_NOVELS_DIR}/test-series"
  NF_CONFIRM_STATE_DIR="${HOME}/.local/state/novel-forge/confirmations"
  NF_PROMOTION_STATE_DIR="${HOME}/.local/state/novel-forge/promotions"
  NF_VALIDATOR_BIN="${NF_TEST_TMP}/clean-validator"
  NF_CONFIRM_NOW_EPOCH=1000
  printf '%s\n' '#!/usr/bin/env bash' 'printf '\''{"summary":{"candidates":0,"violations":0}}\\n'\''' > "$NF_VALIDATOR_BIN"
  chmod +x "$NF_VALIDATOR_BIN"
  mkdir -p "${NF_SERIES_DIR}/canon" "${NF_SERIES_DIR}/lore" \
    "${NF_SERIES_DIR}/book/manuscript" "${NF_SERIES_DIR}/.forge/staging/artefacts"
  nf_ledger_init_series "$NF_SERIES_DIR"

  git -C "$NF_SERIES_DIR" init -q
  git -C "$NF_SERIES_DIR" config user.name "Novel Forge Test"
  git -C "$NF_SERIES_DIR" config user.email "forge@example.invalid"
  printf '%s\n' "baseline" > "${NF_SERIES_DIR}/README.md"
  git -C "$NF_SERIES_DIR" add README.md .gitignore .forge/lifecycle.jsonl
  git -C "$NF_SERIES_DIR" -c commit.gpgsign=false commit -qm "baseline"
}

teardown() {
  nf_sandbox_teardown
}

make_artefact() {
  local identifier="$1"
  local target="$2"
  local body="$3"
  local prior="${4:-proposed}"
  local supersedes="${5:-}"
  local finding_id="${6:-}"
  local artefact="${NF_SERIES_DIR}/.forge/staging/artefacts/${identifier}"

  mkdir -p "${artefact}/files"
  printf '%s\n' '---' "status: ${prior}" '---' "$body" > "${artefact}/files/content.md"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$target" "files/content.md" "$prior" "accepted" "$supersedes" "$finding_id" > "${artefact}/manifest.tsv"
}

validate_and_confirm() {
  local identifier="$1"

  nf_promotion_validate_artifact "$NF_SERIES_DIR" "$identifier"
  nf_confirmation_issue "$identifier" "$NF_PROMOTION_ARTEFACT_HASH"
  PROMOTION_TOKEN="$NF_CONFIRMATION_TOKEN"
}

promote_artefact() {
  local identifier="$1"

  validate_and_confirm "$identifier"
  nf_promote "$NF_SERIES_DIR" "$identifier" "$PROMOTION_TOKEN"
  PROMOTED_TRANSACTION="$NF_PROMOTION_TRANSACTION_ID"
}

@test "an unvalidated artefact fails before confirmation and leaves canon unchanged" {
  make_artefact "unvalidated" "canon/new.md" "candidate"
  local before="$(git -C "$NF_SERIES_DIR" status --short)"

  if nf_promote "$NF_SERIES_DIR" "unvalidated" "fabricated"; then
    false
  fi

  [ "$NF_PROMOTION_FAIL_REASON" = "artefact_not_validated" ]
  [ ! -e "${NF_SERIES_DIR}/canon/new.md" ]
  [ "$(git -C "$NF_SERIES_DIR" status --short)" = "$before" ]
}

@test "the in-code region check rejects a target outside canon" {
  make_artefact "escape" ".forge/staging/escaped.md" "candidate"

  if nf_promotion_validate_artifact "$NF_SERIES_DIR" "escape"; then
    false
  fi

  [ "$NF_PROMOTION_FAIL_REASON" = "target_outside_canon" ]
  [ ! -e "${NF_SERIES_DIR}/.forge/staging/escaped.md" ]
}

@test "multi-file promotion writes the complete verified set and lifecycle entries" {
  make_artefact "batch" "canon/characters.md" "characters"
  local artefact="${NF_SERIES_DIR}/.forge/staging/artefacts/batch"
  printf '%s\n' '---' 'status: proposed' '---' 'timeline' > "${artefact}/files/timeline.md"
  printf '%s\t%s\t%s\t%s\t\t\n' \
    "canon/timeline.md" "files/timeline.md" "proposed" "accepted" >> "${artefact}/manifest.tsv"

  promote_artefact "batch"

  [ -f "${NF_SERIES_DIR}/canon/characters.md" ]
  [ -f "${NF_SERIES_DIR}/canon/timeline.md" ]
  [ "$(wc -l < "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")" -eq 2 ]
  grep -q '^status: accepted$' "${NF_SERIES_DIR}/canon/characters.md"
  grep -q '^status: accepted$' "${NF_SERIES_DIR}/canon/timeline.md"
}

@test "startup recovery restores interrupted canon content and clears its transaction" {
  printf '%s\n' "before" > "${NF_SERIES_DIR}/canon/fact.md"
  local transaction="${NF_SERIES_DIR}/.forge/transactions/interrupted"
  mkdir -p "${transaction}/backup/canon"
  printf '%s\n' "before" > "${transaction}/backup/canon/fact.md"
  printf '%s\n' "canon/fact.md" > "${transaction}/applied.paths"
  printf '%s\n' "applying" > "${transaction}/phase"
  printf '%s\n' "partial" > "${NF_SERIES_DIR}/canon/fact.md"

  nf_promotion_recover "$NF_SERIES_DIR"

  [ "$(< "${NF_SERIES_DIR}/canon/fact.md")" = "before" ]
  [ ! -e "$transaction" ]
}

@test "promotion creates exactly one scoped commit and leaves unrelated edits uncommitted" {
  printf '%s\n' "author edit" > "${NF_SERIES_DIR}/README.md"
  make_artefact "scoped" "canon/scoped.md" "promoted"
  local before="$(git -C "$NF_SERIES_DIR" rev-list --count HEAD)"
  local committed_paths expected_paths subject

  promote_artefact "scoped"
  committed_paths="$(git -C "$NF_SERIES_DIR" show --format='' --name-only HEAD | LC_ALL=C sort)"
  expected_paths="$(printf '%s\n' \
    ".forge/lifecycle.jsonl" \
    ".forge/promotions/${PROMOTED_TRANSACTION}.jsonl" \
    "canon/scoped.md")"
  subject="$(git -C "$NF_SERIES_DIR" log -1 --format='%s')"

  [ "$(git -C "$NF_SERIES_DIR" rev-list --count HEAD)" -eq $((before + 1)) ]
  [ "$committed_paths" = "$expected_paths" ]
  [ "$subject" = "Promote transaction ${PROMOTED_TRANSACTION} from artefact scoped (1 file)" ]
  [[ "$(git -C "$NF_SERIES_DIR" status --short README.md)" == *"README.md"* ]]
}

@test "a commit failure after staging leaves no staged changes and creates no commit" {
  make_artefact "rollback" "canon/rollback.md" "candidate"
  printf '%s\n' '#!/bin/sh' 'exit 1' > "${NF_SERIES_DIR}/.git/hooks/pre-commit"
  chmod +x "${NF_SERIES_DIR}/.git/hooks/pre-commit"
  local before="$(git -C "$NF_SERIES_DIR" rev-parse HEAD)"
  validate_and_confirm "rollback"

  run nf_promote "$NF_SERIES_DIR" "rollback" "$PROMOTION_TOKEN"

  [ "$status" -ne 0 ]
  [ ! -e "${NF_SERIES_DIR}/canon/rollback.md" ]
  [ -z "$(git -C "$NF_SERIES_DIR" diff --cached)" ]
  [ "$(git -C "$NF_SERIES_DIR" rev-parse HEAD)" = "$before" ]
}

@test "promotion supersedes the prior accepted document with a forward link" {
  printf '%s\n' '---' 'status: accepted' '---' 'old chapter' > "${NF_SERIES_DIR}/book/manuscript/chapter-old.md"
  git -C "$NF_SERIES_DIR" add book/manuscript/chapter-old.md
  git -C "$NF_SERIES_DIR" -c commit.gpgsign=false commit -qm "accepted chapter"
  make_artefact "revision" "book/manuscript/chapter-new.md" "new chapter" "proposed" \
    "book/manuscript/chapter-old.md"

  promote_artefact "revision"

  grep -q '^status: superseded$' "${NF_SERIES_DIR}/book/manuscript/chapter-old.md"
  grep -q '^superseded_by: book/manuscript/chapter-new.md$' "${NF_SERIES_DIR}/book/manuscript/chapter-old.md"
}

@test "an accepted proposed replacement marks its finding resolved" {
  NF_FINDING_RULE_ID="canon.name"
  NF_FINDING_SEVERITY="blocker"
  NF_FINDING_TARGET_PATH="canon/name.md"
  NF_FINDING_LOCATION="line 1"
  NF_FINDING_OBSERVED_TEXT="Jon"
  NF_FINDING_PROPOSED_REPLACEMENT="John"
  NF_FINDING_CANON_SOURCE="canon/characters.md"
  nf_write_finding "${NF_SERIES_DIR}/.forge/staging"
  local finding_id="$NF_FINDING_ID"
  make_artefact "fix" "canon/name.md" "John" "proposed" "" "$finding_id"

  promote_artefact "fix"

  [ "$(nf_manifest_field "${NF_SERIES_DIR}/.forge/staging/findings/${finding_id}.resolved.json" status)" = "resolved" ]
}

@test "history lookup identifies the transaction source timestamp and commit" {
  make_artefact "history-source" "canon/history.md" "fact"
  promote_artefact "history-source"

  nf_promotion_history "$NF_SERIES_DIR" "canon/history.md"

  [ "$NF_PROMOTION_HISTORY_TRANSACTION" = "$PROMOTED_TRANSACTION" ]
  [ "$NF_PROMOTION_HISTORY_SOURCE" = "history-source" ]
  [ -n "$NF_PROMOTION_HISTORY_TIMESTAMP" ]
  [ "$NF_PROMOTION_HISTORY_COMMIT" = "$(git -C "$NF_SERIES_DIR" rev-parse HEAD)" ]
}

@test "revert restores prior content and appends compensating ledger entries" {
  printf '%s\n' '---' 'status: accepted' '---' 'before' > "${NF_SERIES_DIR}/canon/revert.md"
  git -C "$NF_SERIES_DIR" add canon/revert.md
  git -C "$NF_SERIES_DIR" -c commit.gpgsign=false commit -qm "accepted fact"
  make_artefact "revertable" "canon/revert.md" "after"
  promote_artefact "revertable"
  local transaction="$PROMOTED_TRANSACTION"
  local ledger_lines="$(wc -l < "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")"

  nf_promotion_revert "$NF_SERIES_DIR" "$transaction"

  grep -q 'before' "${NF_SERIES_DIR}/canon/revert.md"
  [ "$(wc -l < "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")" -gt "$ledger_lines" ]
  [ "$(git -C "$NF_SERIES_DIR" rev-list --count --grep="Revert promotion ${transaction}" HEAD)" -eq 1 ]
}

@test "revert refuses when a later promotion overlaps and names the conflict" {
  make_artefact "first" "canon/shared.md" "first"
  promote_artefact "first"
  local first_transaction="$PROMOTED_TRANSACTION"
  make_artefact "second" "canon/shared.md" "second"
  promote_artefact "second"
  local second_transaction="$PROMOTED_TRANSACTION"

  if nf_promotion_revert "$NF_SERIES_DIR" "$first_transaction"; then
    false
  fi

  [ "$NF_PROMOTION_FAIL_REASON" = "revert_conflict" ]
  [[ "$NF_PROMOTION_FAIL_DETAIL" == *"$second_transaction"* ]]
  grep -q 'second' "${NF_SERIES_DIR}/canon/shared.md"
}
