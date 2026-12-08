#!/usr/bin/env bats
# allow: SIZE_OK — promotion transaction scenarios share one isolated repository fixture.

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

add_artefact_file() {
  local identifier="$1"
  local source="$2"
  local target="$3"
  local body="$4"
  local artefact="${NF_SERIES_DIR}/.forge/staging/artefacts/${identifier}"

  printf '%s\n' '---' 'status: proposed' '---' "$body" > "${artefact}/files/${source}"
  printf '%s\t%s\t%s\t%s\t\t\n' \
    "$target" "files/${source}" "proposed" "accepted" >> "${artefact}/manifest.tsv"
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

install_flat_cli() {
  local installed="${NF_TEST_TMP}/installed"

  mkdir -p "$installed"
  cp "${NF_REPO_ROOT}/bin/novel-forge" "$installed/novel-forge"
  cp "${NF_REPO_ROOT}/lib/platform.sh" "${NF_REPO_ROOT}/lib/lifecycle.sh" \
    "${NF_REPO_ROOT}/lib/findings.sh" "${NF_REPO_ROOT}/lib/ledger.sh" \
    "${NF_REPO_ROOT}/lib/confirm.sh" "${NF_REPO_ROOT}/lib/promotion.sh" "$installed/"
  chmod +x "$installed/novel-forge"
  NF_INSTALLED_CLI="${installed}/novel-forge"
}

@test "an unvalidated artefact fails before confirmation and leaves canon unchanged" {
  make_artefact "unvalidated" "canon/new.md" "candidate"
  local before
  before="$(git -C "$NF_SERIES_DIR" status --short)"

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
  [ "$(wc -l < "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")" -eq 1 ]
  [ "$(nf_manifest_field "${NF_SERIES_DIR}/.forge/lifecycle.jsonl" outcome)" = "rejected" ]
  [ "$(nf_manifest_field "${NF_SERIES_DIR}/.forge/lifecycle.jsonl" path)" = ".forge/staging/escaped.md" ]
  [ "$(nf_manifest_field "${NF_SERIES_DIR}/.forge/lifecycle.jsonl" supported_operation)" = "promotion" ]
}

@test "the defence-in-depth region predicate records its own rejection" {
  if nf_region_reject_write "$NF_SERIES_DIR" "canon/characters.md" "agent"; then
    false
  fi

  [ "$NF_PROMOTION_FAIL_REASON" = "canon_write_denied" ]
  [ "$(wc -l < "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")" -eq 1 ]
  [ "$(nf_manifest_field "${NF_SERIES_DIR}/.forge/lifecycle.jsonl" outcome)" = "rejected" ]
  [ "$(nf_manifest_field "${NF_SERIES_DIR}/.forge/lifecycle.jsonl" path)" = "canon/characters.md" ]
  [ "$(nf_manifest_field "${NF_SERIES_DIR}/.forge/lifecycle.jsonl" supported_operation)" = "promotion" ]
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

@test "a read-only CLI command recovers a process killed after its first canon write" {
  make_artefact "interrupted" "canon/first.md" "first"
  add_artefact_file "interrupted" "second.md" "canon/second.md" "second"
  add_artefact_file "interrupted" "third.md" "canon/third.md" "third"
  validate_and_confirm "interrupted"
  local interrupted_token="$PROMOTION_TOKEN"
  local marker="${NF_TEST_TMP}/first-installed"
  local runner="${NF_TEST_TMP}/run-promotion.sh"
  local log="${NF_TEST_TMP}/interrupted.log"
  local pid deadline transaction=""

  cat > "$runner" <<'RUNNER'
#!/usr/bin/env bash
set -uo pipefail
source "$NF_REPO_ROOT/lib/platform.sh"
source "$NF_REPO_ROOT/lib/lifecycle.sh"
source "$NF_REPO_ROOT/lib/findings.sh"
source "$NF_REPO_ROOT/lib/ledger.sh"
source "$NF_REPO_ROOT/lib/confirm.sh"
source "$NF_REPO_ROOT/lib/promotion.sh"
mv() {
  local final argument
  for argument in "$@"; do final="$argument"; done
  if [[ "$final" == "$NF_SERIES_DIR/canon/first.md" ]]; then
    command mv "$@" || return 1
    : > "$NF_INTERRUPT_MARKER"
    while [[ ! -e "${NF_INTERRUPT_MARKER}.release" ]]; do :; done
    return 0
  fi
  command mv "$@"
}
nf_promote "$NF_SERIES_DIR" interrupted "$NF_INTERRUPT_TOKEN"
RUNNER
  chmod +x "$runner"

  env HOME="$HOME" NF_SERIES_DIR="$NF_SERIES_DIR" \
    NF_CONFIRM_STATE_DIR="$NF_CONFIRM_STATE_DIR" NF_CONFIRM_NOW_EPOCH="$NF_CONFIRM_NOW_EPOCH" \
    NF_PROMOTION_STATE_DIR="$NF_PROMOTION_STATE_DIR" NF_VALIDATOR_BIN="$NF_VALIDATOR_BIN" \
    NF_INTERRUPT_MARKER="$marker" NF_INTERRUPT_TOKEN="$interrupted_token" \
    NF_REPO_ROOT="$NF_REPO_ROOT" "$runner" > "$log" 2>&1 &
  pid=$!
  deadline=$((SECONDS + 30))

  while kill -0 "$pid" 2> /dev/null && [ "$SECONDS" -lt "$deadline" ]; do
    if [ -f "$marker" ]; then
      transaction="$(find "${NF_SERIES_DIR}/.forge/transactions" -mindepth 1 -maxdepth 1 -type d -print -quit)"
      [ -n "$transaction" ] && [ "$(< "${transaction}/phase")" = "applying" ] && break
    fi
  done

  kill -9 "$pid" 2> /dev/null || true
  wait "$pid" 2> /dev/null || true
  if [ -z "$transaction" ] || [ ! -f "$marker" ]; then
    printf 'never observed the first installed file; runner log:\n%s\n' "$(< "$log")" >&2
    return 1
  fi
  [ -f "${NF_SERIES_DIR}/canon/first.md" ]
  [ ! -e "${NF_SERIES_DIR}/canon/second.md" ]
  [ ! -e "${NF_SERIES_DIR}/canon/third.md" ]

  printf '%s\n' 'name: Test Series' > "${NF_SERIES_DIR}/SERIES.yaml"
  install_flat_cli
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" "$NF_INSTALLED_CLI" findings "$NF_SERIES_DIR"

  [ "$status" -eq 0 ]
  [[ "$output" == *"No open findings"* ]]
  if [ -e "${NF_SERIES_DIR}/canon/first.md" ]; then
    printf 'read-only CLI exposed the interrupted promotion instead of recovering it\n' >&2
    return 1
  fi
  [ ! -e "${NF_SERIES_DIR}/canon/first.md" ]
  [ ! -e "${NF_SERIES_DIR}/canon/second.md" ]
  [ ! -e "${NF_SERIES_DIR}/canon/third.md" ]
  [ -d "${NF_SERIES_DIR}/.forge/recovered/$(basename "$transaction")" ]
  [ -z "$(find "${NF_SERIES_DIR}/.forge/transactions" -mindepth 1 -maxdepth 1 -type d -print -quit)" ]
}

@test "promotion creates exactly one scoped commit and leaves unrelated edits uncommitted" {
  printf '%s\n' "author edit" > "${NF_SERIES_DIR}/README.md"
  make_artefact "scoped" "canon/scoped.md" "promoted"
  local before committed_paths expected_paths subject
  before="$(git -C "$NF_SERIES_DIR" rev-list --count HEAD)"

  promote_artefact "scoped"
  committed_paths="$(git -C "$NF_SERIES_DIR" show --format='' --name-only HEAD | LC_ALL=C sort)"
  expected_paths="$(printf '%s\n' \
    ".forge/lifecycle.jsonl" \
    ".forge/lifecycle.seal" \
    ".forge/promotions/${PROMOTED_TRANSACTION}.jsonl" \
    "canon/scoped.md" | LC_ALL=C sort)"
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
  local before
  before="$(git -C "$NF_SERIES_DIR" rev-parse HEAD)"
  validate_and_confirm "rollback"

  run nf_promote "$NF_SERIES_DIR" "rollback" "$PROMOTION_TOKEN"

  [ "$status" -ne 0 ]
  [ ! -e "${NF_SERIES_DIR}/canon/rollback.md" ]
  [ -z "$(git -C "$NF_SERIES_DIR" diff --cached)" ]
  [ "$(git -C "$NF_SERIES_DIR" rev-parse HEAD)" = "$before" ]
}

@test "a rollback failure reports the surviving repository state and recovery transaction" {
  make_artefact "rollback-failure" "canon/rollback-failure.md" "candidate"
  printf '%s\n' '#!/bin/sh' 'exit 1' > "${NF_SERIES_DIR}/.git/hooks/pre-commit"
  chmod +x "${NF_SERIES_DIR}/.git/hooks/pre-commit"
  validate_and_confirm "rollback-failure"
  local transaction
  mv() {
    local source="$1"
    local final argument
    for argument in "$@"; do final="$argument"; done
    if [[ "$source" == "${NF_SERIES_DIR}/canon/rollback-failure.md" &&
          "$final" == *"/rolled-back/canon/rollback-failure.md" ]]; then
      return 1
    fi
    command mv "$@"
  }

  if nf_promote "$NF_SERIES_DIR" "rollback-failure" "$PROMOTION_TOKEN"; then
    false
  fi
  transaction="${NF_SERIES_DIR}/.forge/transactions/${NF_PROMOTION_TRANSACTION_ID}"

  [ "$NF_PROMOTION_FAIL_REASON" = "rollback_failed" ]
  [ "$NF_PROMOTION_REPOSITORY_STATE" = \
    "complete post-promotion file set without a completed promotion commit" ]
  [[ "$NF_PROMOTION_FAIL_DETAIL" == *"$NF_PROMOTION_REPOSITORY_STATE"* ]]
  [[ "$NF_PROMOTION_FAIL_DETAIL" == *"$transaction"* ]]
  [ -f "${NF_SERIES_DIR}/canon/rollback-failure.md" ]
  [ -d "$transaction" ]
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

@test "a finding-resolution failure rolls back a marker written by the failing resolver" {
  NF_FINDING_RULE_ID="canon.name"
  NF_FINDING_SEVERITY="blocker"
  NF_FINDING_TARGET_PATH="canon/name.md"
  NF_FINDING_LOCATION="line 1"
  NF_FINDING_OBSERVED_TEXT="Jon"
  NF_FINDING_PROPOSED_REPLACEMENT="John"
  NF_FINDING_CANON_SOURCE="canon/characters.md"
  nf_write_finding "${NF_SERIES_DIR}/.forge/staging"
  local finding_id="$NF_FINDING_ID"
  local resolution="${NF_SERIES_DIR}/.forge/staging/findings/${finding_id}.resolved.json"
  make_artefact "failed-finding" "canon/name.md" "John" "proposed" "" "$finding_id"
  validate_and_confirm "failed-finding"
  nf_mark_finding_resolved() {
    printf '%s\n' '{"status":"resolved"}' > "$resolution"
    NF_FINDING_PATH="$resolution"
    return 1
  }

  if nf_promote "$NF_SERIES_DIR" "failed-finding" "$PROMOTION_TOKEN"; then
    printf 'promotion unexpectedly survived finding-resolution failure\n' >&2
    return 1
  fi

  if [ -e "$resolution" ]; then
    printf 'finding resolution survived rollback because its compensation was not journaled first\n' >&2
    return 1
  fi
  [ ! -e "${NF_SERIES_DIR}/canon/name.md" ]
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
  local ledger_lines
  ledger_lines="$(wc -l < "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")"

  nf_promotion_revert "$NF_SERIES_DIR" "$transaction"

  grep -q 'before' "${NF_SERIES_DIR}/canon/revert.md"
  [ "$(wc -l < "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")" -gt "$ledger_lines" ]
  [ "$(git -C "$NF_SERIES_DIR" rev-list --count --grep="Revert promotion ${transaction}" HEAD)" -eq 1 ]
}

@test "a revert commit failure restores canon ledger index and HEAD exactly" {
  printf '%s\n' '---' 'status: accepted' '---' 'before' > "${NF_SERIES_DIR}/canon/revert-failure.md"
  git -C "$NF_SERIES_DIR" add canon/revert-failure.md
  git -C "$NF_SERIES_DIR" -c commit.gpgsign=false commit -qm "accepted revert failure baseline"
  make_artefact "revert-failure" "canon/revert-failure.md" "after"
  promote_artefact "revert-failure"
  local promoted="$PROMOTED_TRANSACTION"
  local canon_before ledger_before seal_before head_before index_before
  canon_before="$(nf_sha256 "${NF_SERIES_DIR}/canon/revert-failure.md")"
  ledger_before="$(nf_sha256 "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")"
  seal_before="$(nf_sha256 "${NF_SERIES_DIR}/.forge/lifecycle.seal")"
  head_before="$(git -C "$NF_SERIES_DIR" rev-parse HEAD)"
  index_before="$(git -C "$NF_SERIES_DIR" diff --cached)"
  printf '%s\n' '#!/bin/sh' 'exit 1' > "${NF_SERIES_DIR}/.git/hooks/pre-commit"
  chmod +x "${NF_SERIES_DIR}/.git/hooks/pre-commit"

  if nf_promotion_revert "$NF_SERIES_DIR" "$promoted"; then
    printf 'revert unexpectedly survived commit-hook failure\n' >&2
    return 1
  fi

  [ "$NF_PROMOTION_FAIL_REASON" = "commit_failed" ]
  if [ "$(nf_sha256 "${NF_SERIES_DIR}/canon/revert-failure.md")" != "$canon_before" ]; then
    printf 'failed revert changed canon instead of restoring the pre-revert bytes\n' >&2
    return 1
  fi
  [ "$(nf_sha256 "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")" = "$ledger_before" ]
  [ "$(nf_sha256 "${NF_SERIES_DIR}/.forge/lifecycle.seal")" = "$seal_before" ]
  [ "$(git -C "$NF_SERIES_DIR" rev-parse HEAD)" = "$head_before" ]
  [ "$(git -C "$NF_SERIES_DIR" diff --cached)" = "$index_before" ]
}

@test "a read-only CLI command recovers a revert killed after its first canon mutation" {
  make_artefact "revert-crash" "canon/revert-first.md" "first promoted"
  add_artefact_file "revert-crash" "second.md" "canon/revert-second.md" "second promoted"
  promote_artefact "revert-crash"
  local promoted="$PROMOTED_TRANSACTION"
  local first_hash second_hash ledger_hash seal_hash head
  first_hash="$(nf_sha256 "${NF_SERIES_DIR}/canon/revert-first.md")"
  second_hash="$(nf_sha256 "${NF_SERIES_DIR}/canon/revert-second.md")"
  ledger_hash="$(nf_sha256 "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")"
  seal_hash="$(nf_sha256 "${NF_SERIES_DIR}/.forge/lifecycle.seal")"
  head="$(git -C "$NF_SERIES_DIR" rev-parse HEAD)"
  local marker="${NF_TEST_TMP}/revert-first-mutated"
  local runner="${NF_TEST_TMP}/run-revert.sh"
  local log="${NF_TEST_TMP}/revert-interrupted.log"
  local pid deadline transaction=""

  cat > "$runner" <<'RUNNER'
#!/usr/bin/env bash
set -uo pipefail
source "$NF_REPO_ROOT/lib/platform.sh"
source "$NF_REPO_ROOT/lib/lifecycle.sh"
source "$NF_REPO_ROOT/lib/findings.sh"
source "$NF_REPO_ROOT/lib/ledger.sh"
source "$NF_REPO_ROOT/lib/confirm.sh"
source "$NF_REPO_ROOT/lib/promotion.sh"
mv() {
  local source="$1"
  local final argument
  for argument in "$@"; do final="$argument"; done
  if [[ "$source" == "$NF_SERIES_DIR/canon/revert-first.md" && "$final" == */removed/canon/revert-first.md ]]; then
    command mv "$@" || return 1
    : > "$NF_INTERRUPT_MARKER"
    while [[ ! -e "${NF_INTERRUPT_MARKER}.release" ]]; do :; done
    return 0
  fi
  command mv "$@"
}
nf_promotion_revert "$NF_SERIES_DIR" "$NF_SOURCE_TRANSACTION"
RUNNER
  chmod +x "$runner"

  env HOME="$HOME" NF_SERIES_DIR="$NF_SERIES_DIR" \
    NF_CONFIRM_STATE_DIR="$NF_CONFIRM_STATE_DIR" NF_PROMOTION_STATE_DIR="$NF_PROMOTION_STATE_DIR" \
    NF_INTERRUPT_MARKER="$marker" NF_SOURCE_TRANSACTION="$promoted" \
    NF_REPO_ROOT="$NF_REPO_ROOT" "$runner" > "$log" 2>&1 &
  pid=$!
  deadline=$((SECONDS + 30))

  while kill -0 "$pid" 2> /dev/null && [ "$SECONDS" -lt "$deadline" ]; do
    if [ -f "$marker" ]; then
      transaction="$(find "${NF_SERIES_DIR}/.forge/transactions" -mindepth 1 -maxdepth 1 -type d -print -quit)"
      [ -n "$transaction" ] && [ "$(< "${transaction}/phase")" = "applying" ] && break
    fi
  done

  kill -9 "$pid" 2> /dev/null || true
  wait "$pid" 2> /dev/null || true
  if [ -z "$transaction" ] || [ ! -f "$marker" ]; then
    printf 'never observed the first revert mutation; runner log:\n%s\n' "$(< "$log")" >&2
    return 1
  fi
  [ ! -e "${NF_SERIES_DIR}/canon/revert-first.md" ]
  [ -f "${NF_SERIES_DIR}/canon/revert-second.md" ]

  printf '%s\n' 'name: Test Series' > "${NF_SERIES_DIR}/SERIES.yaml"
  install_flat_cli
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" "$NF_INSTALLED_CLI" findings "$NF_SERIES_DIR"

  [ "$status" -eq 0 ]
  [ "$(nf_sha256 "${NF_SERIES_DIR}/canon/revert-first.md")" = "$first_hash" ]
  [ "$(nf_sha256 "${NF_SERIES_DIR}/canon/revert-second.md")" = "$second_hash" ]
  [ "$(nf_sha256 "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")" = "$ledger_hash" ]
  [ "$(nf_sha256 "${NF_SERIES_DIR}/.forge/lifecycle.seal")" = "$seal_hash" ]
  [ "$(git -C "$NF_SERIES_DIR" rev-parse HEAD)" = "$head" ]
  [ -d "${NF_SERIES_DIR}/.forge/recovered/$(basename "$transaction")" ]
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

stage_finding() {
  NF_FINDING_RULE_ID="prose.adverb"
  NF_FINDING_SEVERITY="note"
  NF_FINDING_TARGET_PATH="$1"
  NF_FINDING_LOCATION="line $2"
  NF_FINDING_OBSERVED_TEXT="$3"
  NF_FINDING_PROPOSED_REPLACEMENT=""
  NF_FINDING_CANON_SOURCE="canon/characters.md"
  nf_write_finding "${NF_SERIES_DIR}/.forge/staging"
}

@test "findings are listed in the order they appear in the manuscript" {
  stage_finding "book/manuscript/chapter-02-two.md" 7 "quickly"
  stage_finding "book/manuscript/chapter-01-one.md" 100 "softly"
  stage_finding "book/manuscript/chapter-02-two.md" 3 "gently"
  stage_finding "book/manuscript/chapter-01-one.md" 9 "sadly"

  printf '%s\n' 'name: Test Series' > "${NF_SERIES_DIR}/SERIES.yaml"
  install_flat_cli
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" "$NF_INSTALLED_CLI" findings "$NF_SERIES_DIR"

  [ "$status" -eq 0 ]
  local listed
  listed="$(printf '%s\n' "$output" | sed -n 's/.*\] \(.*\) (line \([0-9]*\))$/\1:\2/p')"
  [ "$listed" = "book/manuscript/chapter-01-one.md:9
book/manuscript/chapter-01-one.md:100
book/manuscript/chapter-02-two.md:3
book/manuscript/chapter-02-two.md:7" ]
}

@test "a bare series name resolves under the configured novels directory" {
  printf '%s\n' 'name: Test Series' > "${NF_SERIES_DIR}/SERIES.yaml"
  install_flat_cli
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" "$NF_INSTALLED_CLI" findings test-series

  [ "$status" -eq 0 ]
}

@test "a bare series name resolves beside the author's current directory" {
  printf '%s\n' 'name: Test Series' > "${NF_SERIES_DIR}/SERIES.yaml"
  install_flat_cli
  local elsewhere="${NF_TEST_TMP}/elsewhere"
  mkdir -p "$elsewhere"

  cd "$NF_NOVELS_DIR"
  run env HOME="$HOME" NF_NOVELS_DIR="$elsewhere" "$NF_INSTALLED_CLI" findings test-series

  [ "$status" -eq 0 ]
}

@test "an unresolvable series names every directory that was searched" {
  install_flat_cli
  local elsewhere="${NF_TEST_TMP}/elsewhere"
  mkdir -p "$elsewhere"

  cd "$elsewhere"
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" "$NF_INSTALLED_CLI" findings absent-series

  [ "$status" -ne 0 ]
  [[ "$output" == *"${NF_NOVELS_DIR}/absent-series"* ]]
  [[ "$output" == *"${elsewhere}/absent-series"* ]]
}

@test "promotion refuses to supersede a canon file that changed outside it" {
  make_artefact "first" "book/manuscript/chapter-old.md" "the accepted text" "imported"
  promote_artefact "first"

  local accepted="${NF_SERIES_DIR}/book/manuscript/chapter-old.md"
  printf '%s\n' "a line nothing recorded" >> "$accepted"

  make_artefact "second" "book/manuscript/chapter-new.md" "a later revision" "proposed" \
    "book/manuscript/chapter-old.md"
  validate_and_confirm "second"
  # nf_promote directly: promote_artefact ends in an assignment, so its own
  # exit status is always zero and says nothing about the promotion.
  if nf_promote "$NF_SERIES_DIR" "second" "$PROMOTION_TOKEN"; then
    false
  fi

  [ "$NF_PROMOTION_FAIL_REASON" = "target_drifted" ]
  # The out-of-band change survives, and the supersession never happened.
  grep -q "a line nothing recorded" "$accepted"
  [ ! -e "${NF_SERIES_DIR}/book/manuscript/chapter-new.md" ]
}

@test "a series with no forge directory is named as unstaged, not as locked" {
  local series="${NF_TEST_TMP}/unstaged-series"
  mkdir -p "${series}/canon"
  printf '%s\n' 'name: Unstaged' > "${series}/SERIES.yaml"

  local rc=0
  nf_promotion_acquire_lock "$series" || rc=$?

  [ "$rc" -ne 0 ]
  [ "$NF_PROMOTION_FAIL_REASON" = "series_not_staged" ]
  [[ "$NF_PROMOTION_FAIL_DETAIL" != *"another promotion owns"* ]]
  [[ "$NF_PROMOTION_FAIL_DETAIL" == *".forge"* ]]
}

@test "a real lock holder is still reported as contention" {
  local series="${NF_TEST_TMP}/locked-series"
  mkdir -p "${series}/.forge/promotion.lock"
  printf '%s\n' "$$" > "${series}/.forge/promotion.lock/pid"

  local rc=0
  nf_promotion_acquire_lock "$series" || rc=$?

  [ "$rc" -ne 0 ]
  [ "$NF_PROMOTION_FAIL_REASON" = "promotion_busy" ]
}

@test "the command tells an author with nothing staged what to do next" {
  local bare="${NF_NOVELS_DIR}/nothing-staged"
  mkdir -p "${bare}/canon"
  printf '%s\n' 'name: Nothing Staged' > "${bare}/SERIES.yaml"
  printf '%s\n' 'name: Test Series' > "${NF_SERIES_DIR}/SERIES.yaml"
  install_flat_cli

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" "$NF_INSTALLED_CLI" reconcile nothing-staged

  [ "$status" -ne 0 ]
  [[ "$output" == *"nothing has been staged for this series yet"* ]]
  [[ "$output" == *"DropZone"* ]]
  [[ "$output" != *"another promotion owns"* ]]
  [[ "$output" != *"correct the named filesystem problem"* ]]
}
