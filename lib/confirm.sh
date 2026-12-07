#!/usr/bin/env bash
# confirm.sh — short-lived author confirmation capabilities for novel-forge
# Sourced by the trusted confirmation surface and promotion operation.
#
# Requires: lib/platform.sh sourced first. The default lifetime is 15 minutes.
# Token records live under user state, outside the novels repository presented
# to the editorial agent. Results are returned through NF_CONFIRMATION_* globals.

# shellcheck disable=SC2034

NF_CONFIRM_TTL_SECONDS="${NF_CONFIRM_TTL_SECONDS:-900}"
NF_CONFIRM_STATE_DIR="${NF_CONFIRM_STATE_DIR:-${HOME}/.local/state/novel-forge/confirmations}"
NF_CONFIRM_NOW_EPOCH="${NF_CONFIRM_NOW_EPOCH:-}"

NF_CONFIRMATION_TOKEN=""
NF_CONFIRMATION_RECORD=""
NF_CONFIRMATION_ARTEFACT_ID=""
NF_CONFIRMATION_CONTENT_HASH=""
NF_CONFIRMATION_EXPIRES_AT=""
NF_CONFIRMATION_FAIL_REASON=""
NF_CONFIRMATION_FAIL_DETAIL=""

nf_confirmation_now() {
  if [[ -n "$NF_CONFIRM_NOW_EPOCH" ]]; then
    printf '%s\n' "$NF_CONFIRM_NOW_EPOCH"
  else
    date -u '+%s'
  fi
}

nf_confirmation_random_token() {
  LC_ALL=C od -An -N24 -tx1 /dev/urandom | tr -d ' \n'
}

nf_confirmation_record_path() {
  local token="$1"

  case "$token" in
    *[!0-9a-f]*|'') return 1 ;;
  esac
  printf '%s/%s.token\n' "$NF_CONFIRM_STATE_DIR" "$token"
}

nf_confirmation_issue() {
  local artefact_id="$1"
  local content_hash="$2"
  local now expires record

  NF_CONFIRMATION_TOKEN=""
  NF_CONFIRMATION_RECORD=""
  NF_CONFIRMATION_FAIL_REASON=""
  NF_CONFIRMATION_FAIL_DETAIL=""
  case "$artefact_id$content_hash" in
    *$'\n'*|*$'\r'*|*$'\t'*)
      NF_CONFIRMATION_FAIL_REASON="invalid_binding"
      NF_CONFIRMATION_FAIL_DETAIL="artefact identifiers and hashes must be single-line values"
      return 1
      ;;
  esac
  [[ -n "$artefact_id" && -n "$content_hash" ]] || return 1

  umask 077
  mkdir -p "$NF_CONFIRM_STATE_DIR" || return 1
  chmod 700 "$NF_CONFIRM_STATE_DIR" || return 1
  now="$(nf_confirmation_now)" || return 1
  expires=$((now + NF_CONFIRM_TTL_SECONDS))
  NF_CONFIRMATION_TOKEN="$(nf_confirmation_random_token)" || return 1
  record="$(nf_confirmation_record_path "$NF_CONFIRMATION_TOKEN")" || return 1

  printf '%s\t%s\t%s\t%s\n' "$artefact_id" "$content_hash" "$now" "$expires" > "$record" || return 1
  chmod 600 "$record" || return 1
  NF_CONFIRMATION_RECORD="$record"
  NF_CONFIRMATION_ARTEFACT_ID="$artefact_id"
  NF_CONFIRMATION_CONTENT_HASH="$content_hash"
  NF_CONFIRMATION_EXPIRES_AT="$expires"
}

nf_confirmation_load() {
  local token="$1"
  local record issued

  NF_CONFIRMATION_RECORD=""
  record="$(nf_confirmation_record_path "$token")" || return 1
  [[ -f "$record" ]] || return 1
  IFS=$'\t' read -r NF_CONFIRMATION_ARTEFACT_ID NF_CONFIRMATION_CONTENT_HASH issued NF_CONFIRMATION_EXPIRES_AT < "$record"
  [[ -n "$NF_CONFIRMATION_ARTEFACT_ID" && -n "$NF_CONFIRMATION_CONTENT_HASH" &&
     "$issued" =~ ^[0-9]+$ && "$NF_CONFIRMATION_EXPIRES_AT" =~ ^[0-9]+$ ]] || return 1
  NF_CONFIRMATION_RECORD="$record"
}

nf_confirmation_validate() {
  local token="$1"
  local artefact_id="$2"
  local content_hash="$3"
  local now

  NF_CONFIRMATION_FAIL_REASON=""
  NF_CONFIRMATION_FAIL_DETAIL=""
  if ! nf_confirmation_load "$token"; then
    NF_CONFIRMATION_FAIL_REASON="invalid_token"
    NF_CONFIRMATION_FAIL_DETAIL="confirmation token is unknown"
    return 1
  fi
  if [[ -e "${NF_CONFIRMATION_RECORD}.used" ]]; then
    NF_CONFIRMATION_FAIL_REASON="token_already_used"
    NF_CONFIRMATION_FAIL_DETAIL="confirmation token has already been used"
    return 1
  fi
  if [[ "$artefact_id" != "$NF_CONFIRMATION_ARTEFACT_ID" ]]; then
    NF_CONFIRMATION_FAIL_REASON="invalid_token"
    NF_CONFIRMATION_FAIL_DETAIL="confirmation token belongs to a different artefact"
    return 1
  fi
  if [[ "$content_hash" != "$NF_CONFIRMATION_CONTENT_HASH" ]]; then
    NF_CONFIRMATION_FAIL_REASON="content_changed"
    NF_CONFIRMATION_FAIL_DETAIL="artefact content changed after confirmation"
    return 1
  fi
  now="$(nf_confirmation_now)" || return 1
  if [[ "$now" -gt "$NF_CONFIRMATION_EXPIRES_AT" ]]; then
    NF_CONFIRMATION_FAIL_REASON="token_expired"
    NF_CONFIRMATION_FAIL_DETAIL="confirmation token has expired"
    return 1
  fi
}

nf_confirmation_claim() {
  local token="$1"
  local artefact_id="$2"
  local content_hash="$3"
  local claim

  nf_confirmation_validate "$token" "$artefact_id" "$content_hash" || return 1
  claim="${NF_CONFIRMATION_RECORD}.claim"
  if ! (set -C; printf '%s\n' "$$" > "$claim") 2>/dev/null; then
    NF_CONFIRMATION_FAIL_REASON="token_already_used"
    NF_CONFIRMATION_FAIL_DETAIL="confirmation token is already claimed"
    return 1
  fi
}

nf_confirmation_release() {
  local token="$1"
  local record

  record="$(nf_confirmation_record_path "$token")" || return 1
  rm -f "${record}.claim"
}

nf_confirmation_finalize() {
  local token="$1"
  local record now

  record="$(nf_confirmation_record_path "$token")" || return 1
  [[ -f "${record}.claim" ]] || return 1
  now="$(nf_confirmation_now)" || return 1
  printf '%s\n' "$now" > "${record}.used.tmp.$$" || return 1
  mv "${record}.used.tmp.$$" "${record}.used" || return 1
  rm -f "${record}.claim"
}

nf_confirmation_reopen() {
  local token="$1"
  local record

  record="$(nf_confirmation_record_path "$token")" || return 1
  rm -f "${record}.used" "${record}.claim"
}

nf_confirmation_consume() {
  local token="$1"

  nf_confirmation_claim "$token" "$2" "$3" || return 1
  if ! nf_confirmation_finalize "$token"; then
    nf_confirmation_release "$token"
    return 1
  fi
}

nf_confirmation_request_author() {
  local artefact_id="$1"
  local content_hash="$2"
  local response expected="CONFIRM ${artefact_id} ${content_hash}"

  # The permission bits on /dev/tty say readable and writable even when the
  # process has no controlling terminal; only opening it reports that.
  { : < /dev/tty; } 2> /dev/null || {
    NF_CONFIRMATION_FAIL_REASON="author_terminal_unavailable"
    NF_CONFIRMATION_FAIL_DETAIL="trusted confirmation requires an interactive author terminal"
    return 1
  }
  printf 'Review complete. Type exactly: %s\n> ' "$expected" > /dev/tty
  IFS= read -r response < /dev/tty || {
    NF_CONFIRMATION_FAIL_REASON="author_declined"
    NF_CONFIRMATION_FAIL_DETAIL="the confirmation prompt ended before an answer was given"
    return 1
  }
  if [[ "$response" != "$expected" ]]; then
    NF_CONFIRMATION_FAIL_REASON="author_declined"
    NF_CONFIRMATION_FAIL_DETAIL="author did not enter the required confirmation"
    return 1
  fi

  # The caller passes NF_CONFIRMATION_TOKEN straight to the promotion in the
  # same process. Printing it would put a live single-use credential into the
  # author's scrollback to be pasted into a browser question that the terminal
  # confirmation replaced.
  nf_confirmation_issue "$artefact_id" "$content_hash" || return 1
}
