#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  # shellcheck source=lib/confirm.sh
  source "${NF_REPO_ROOT}/lib/confirm.sh"

  NF_CONFIRM_STATE_DIR="${HOME}/.local/state/novel-forge/confirmations"
  NF_CONFIRM_NOW_EPOCH=1000
}

teardown() {
  nf_sandbox_teardown
}

issue_token() {
  nf_confirmation_issue "artefact-1" "hash-a"
  ISSUED_TOKEN="$NF_CONFIRMATION_TOKEN"
}

@test "issued token is bound to the artefact identifier and content hash" {
  issue_token

  nf_confirmation_validate "$ISSUED_TOKEN" "artefact-1" "hash-a"

  [ "$NF_CONFIRMATION_ARTEFACT_ID" = "artefact-1" ]
  [ "$NF_CONFIRMATION_CONTENT_HASH" = "hash-a" ]
}

@test "token state is stored outside the agent-readable novels repository" {
  issue_token

  [[ "$NF_CONFIRMATION_RECORD" == "${HOME}/.local/state/novel-forge/confirmations/"* ]]
  [[ "$NF_CONFIRMATION_RECORD" != "${NF_NOVELS_DIR}/"* ]]
  [ "$(nf_file_mode "$NF_CONFIRM_STATE_DIR")" = "700" ]
  [ "$(nf_file_mode "$NF_CONFIRMATION_RECORD")" = "600" ]
}

@test "a consumed token is refused on second use" {
  issue_token
  nf_confirmation_consume "$ISSUED_TOKEN" "artefact-1" "hash-a"

  if nf_confirmation_consume "$ISSUED_TOKEN" "artefact-1" "hash-a"; then
    false
  fi

  [ "$NF_CONFIRMATION_FAIL_REASON" = "token_already_used" ]
}

@test "a token is refused after the artefact content hash changes" {
  issue_token

  if nf_confirmation_validate "$ISSUED_TOKEN" "artefact-1" "hash-b"; then
    false
  fi

  [ "$NF_CONFIRMATION_FAIL_REASON" = "content_changed" ]
}

@test "an expired token is refused using the injected clock" {
  NF_CONFIRM_TTL_SECONDS=60
  issue_token
  NF_CONFIRM_NOW_EPOCH=1061

  if nf_confirmation_validate "$ISSUED_TOKEN" "artefact-1" "hash-a"; then
    false
  fi

  [ "$NF_CONFIRMATION_FAIL_REASON" = "token_expired" ]
}

@test "a fabricated token is refused as invalid" {
  if nf_confirmation_validate "agent-fabricated" "artefact-1" "hash-a"; then
    false
  fi

  [ "$NF_CONFIRMATION_FAIL_REASON" = "invalid_token" ]
}
