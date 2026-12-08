#!/usr/bin/env bash
# ledger.sh — append-only document lifecycle records for novel-forge
# Sourced by framework operations and tests. Do not execute directly.
#
# Requires: lib/platform.sh and lib/lifecycle.sh sourced first.
# Results are returned through NF_LEDGER_* globals, never stdout.

# shellcheck disable=SC2034

NF_LEDGER_DOCUMENT_PATH=""
NF_LEDGER_CONTENT_HASH=""
NF_LEDGER_PRIOR_STATE=""
NF_LEDGER_NEW_STATE=""
NF_LEDGER_ACTOR=""
NF_LEDGER_CONFIRMATION_REF=""
NF_LEDGER_TRANSACTION_ID=""
NF_LEDGER_SOURCE_ARTEFACT=""
NF_LEDGER_SUPERSEDED_BY=""

NF_LEDGER_LATEST_JSON=""
NF_LEDGER_LATEST_HASH=""
NF_LEDGER_LATEST_PRIOR_STATE=""
NF_LEDGER_LATEST_STATE=""
NF_LEDGER_FRONT_MATTER_STATE=""
NF_LEDGER_RECORDED_STATE=""
NF_LEDGER_RECORDED_HASH=""
NF_LEDGER_CURRENT_HASH=""
NF_LEDGER_RECONCILED_STATE=""
NF_LEDGER_SEAL_ADOPTED=""
NF_LEDGER_FAIL_REASON=""
NF_LEDGER_FAIL_DETAIL=""

nf_ledger_json_escape() {
  local value="$1"

  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  value="${value//$'\n'/\\n}"
  value="${value//$'\r'/\\r}"
  value="${value//$'\t'/\\t}"
  printf '%s' "$value"
}

nf_ledger_require_utf8() {
  local value

  for value in "$@"; do
    if ! nf_utf8_valid "$value"; then
      NF_LEDGER_FAIL_REASON="invalid_utf8_field"
      NF_LEDGER_FAIL_DETAIL="a lifecycle JSON field is not valid UTF-8"
      return 1
    fi
  done
}

nf_ledger_json_value() {
  local line="$1"
  local key="$2"

  awk -v key="$key" -v line="$line" '
    BEGIN {
      marker = "\"" key "\":"
      start = index(line, marker)
      if (!start) exit 1
      rest = substr(line, start + length(marker))
      sub(/^[[:space:]]*/, "", rest)
      if (substr(rest, 1, 4) == "null") exit 0
      if (substr(rest, 1, 1) != "\"") exit 1
      rest = substr(rest, 2)
      escaped = 0
      for (i = 1; i <= length(rest); i++) {
        ch = substr(rest, i, 1)
        if (escaped) {
          if (ch == "n") printf "\n"
          else if (ch == "r") printf "\r"
          else if (ch == "t") printf "\t"
          else printf "%s", ch
          escaped = 0
        } else if (ch == "\\") {
          escaped = 1
        } else if (ch == "\"") {
          exit 0
        } else {
          printf "%s", ch
        }
      }
      exit 1
    }
  '
}

# The seal records the ledger's exact length and hash after every legal append.
# A later read refuses a file that is shorter, longer, or different from the
# bytes left by that append.
#
# The seal sits beside the ledger and carries no secret, so a process running
# as the author can rewrite both. This is tamper evidence, not tamper proofing,
# and it is the honest limit of what a file beside a file can promise.
nf_ledger_seal_path() {
  printf '%s' "${1}/.forge/lifecycle.seal"
}

nf_ledger_seal_field() {
  local seal="$1"
  local key="$2"
  local line

  [[ -r "$seal" ]] || return 1
  while IFS= read -r line; do
    case "$line" in
      "${key}="*)
        printf '%s' "${line#*=}"
        return 0
        ;;
    esac
  done < "$seal"
  return 1
}

nf_ledger_write_seal() {
  local series_dir="$1"
  local ledger="${series_dir}/.forge/lifecycle.jsonl"
  local seal size hash tmp

  seal="$(nf_ledger_seal_path "$series_dir")"
  [[ -f "$ledger" ]] || return 1
  size="$(nf_file_size "$ledger")" || return 1
  hash="$(nf_sha256 "$ledger")" || return 1

  tmp="${seal}.tmp.$$"
  {
    printf 'size=%s\n' "$size"
    printf 'sha256=%s\n' "$hash"
  } > "$tmp" || return 1
  mv -f "$tmp" "$seal"
}

nf_ledger_adopt_legacy_seal() {
  local series_dir="$1"
  local ledger="${series_dir}/.forge/lifecycle.jsonl"
  local seal

  NF_LEDGER_FAIL_REASON=""
  NF_LEDGER_FAIL_DETAIL=""
  NF_LEDGER_SEAL_ADOPTED=""
  seal="$(nf_ledger_seal_path "$series_dir")"
  if [[ ! -f "$ledger" ]]; then
    NF_LEDGER_FAIL_REASON="ledger_missing"
    NF_LEDGER_FAIL_DETAIL="no lifecycle ledger exists to adopt"
    return 1
  fi
  if [[ -e "$seal" ]]; then
    NF_LEDGER_FAIL_REASON="seal_already_exists"
    NF_LEDGER_FAIL_DETAIL="lifecycle ledger already has a seal"
    return 1
  fi
  if ! nf_ledger_write_seal "$series_dir"; then
    NF_LEDGER_FAIL_REASON="seal_write_failed"
    NF_LEDGER_FAIL_DETAIL="could not write the lifecycle ledger seal"
    return 1
  fi
  NF_LEDGER_SEAL_ADOPTED=true
}

nf_ledger_verify_integrity() {
  local series_dir="$1"
  local ledger="${series_dir}/.forge/lifecycle.jsonl"
  local seal sealed_size sealed_hash current_size current_hash

  NF_LEDGER_FAIL_REASON=""
  NF_LEDGER_FAIL_DETAIL=""
  NF_LEDGER_SEAL_ADOPTED=""
  [[ -f "$ledger" ]] || return 0

  seal="$(nf_ledger_seal_path "$series_dir")"
  if ! current_size="$(nf_file_size "$ledger")"; then
    NF_LEDGER_FAIL_REASON="ledger_unreadable"
    NF_LEDGER_FAIL_DETAIL="could not determine the lifecycle ledger size"
    return 1
  fi

  if [[ ! -f "$seal" ]]; then
    NF_LEDGER_FAIL_REASON="seal_missing"
    NF_LEDGER_FAIL_DETAIL="lifecycle ledger has no seal and cannot be verified"
    return 1
  fi

  sealed_size="$(nf_ledger_seal_field "$seal" size)" || sealed_size=""
  sealed_hash="$(nf_ledger_seal_field "$seal" sha256)" || sealed_hash=""
  if [[ ! "$sealed_size" =~ ^[0-9]+$ || -z "$sealed_hash" ]]; then
    NF_LEDGER_FAIL_REASON="seal_unreadable"
    NF_LEDGER_FAIL_DETAIL="${seal} does not record a size and a hash"
    return 1
  fi

  if [[ "$current_size" -lt "$sealed_size" ]]; then
    NF_LEDGER_FAIL_REASON="ledger_truncated"
    NF_LEDGER_FAIL_DETAIL="lifecycle ledger is ${current_size} bytes; ${sealed_size} were recorded"
    return 1
  fi

  if [[ "$current_size" -gt "$sealed_size" ]]; then
    NF_LEDGER_FAIL_REASON="ledger_unsealed_append"
    NF_LEDGER_FAIL_DETAIL="lifecycle ledger is ${current_size} bytes; only ${sealed_size} were sealed"
    return 1
  fi

  current_hash="$(nf_sha256 "$ledger")" || {
    NF_LEDGER_FAIL_REASON="ledger_unreadable"
    NF_LEDGER_FAIL_DETAIL="could not hash the lifecycle ledger"
    return 1
  }

  if [[ "$current_hash" != "$sealed_hash" ]]; then
    NF_LEDGER_FAIL_REASON="ledger_rewritten"
    NF_LEDGER_FAIL_DETAIL="recorded lifecycle history no longer matches what was written"
    return 1
  fi
}

nf_ledger_init_series() {
  local series_dir="$1"
  local forge_dir="${series_dir}/.forge"
  local ignore_file="${series_dir}/.gitignore"
  local created_ledger=false

  mkdir -p "$forge_dir" || return 1
  if [[ ! -e "${forge_dir}/lifecycle.jsonl" ]]; then
    : > "${forge_dir}/lifecycle.jsonl" || return 1
    created_ledger=true
  fi
  [[ -e "$ignore_file" ]] || : > "$ignore_file"

  if ! grep -q '^# Novel Forge lifecycle ledger$' "$ignore_file"; then
    {
      printf '\n# Novel Forge lifecycle ledger\n'
      printf '.forge/*\n'
      printf '!.forge/lifecycle.jsonl\n'
      printf '!.forge/promotions/\n'
      printf '!.forge/promotions/**\n'
    } >> "$ignore_file"
  fi

  grep -q '^!\.forge/lifecycle\.seal$' "$ignore_file" ||
    printf '!.forge/lifecycle.seal\n' >> "$ignore_file"

  if [[ "$created_ledger" == true ]]; then
    nf_ledger_write_seal "$series_dir" || return 1
  fi

  nf_ledger_verify_integrity "$series_dir"
}

nf_ledger_append() {
  local series_dir="$1"
  local ledger="${series_dir}/.forge/lifecycle.jsonl"
  local timestamp line

  NF_LEDGER_FAIL_REASON=""
  NF_LEDGER_FAIL_DETAIL=""
  nf_ledger_require_utf8 "$NF_LEDGER_DOCUMENT_PATH" "$NF_LEDGER_CONTENT_HASH" \
    "$NF_LEDGER_PRIOR_STATE" "$NF_LEDGER_NEW_STATE" "$NF_LEDGER_ACTOR" \
    "$NF_LEDGER_CONFIRMATION_REF" "$NF_LEDGER_TRANSACTION_ID" \
    "$NF_LEDGER_SOURCE_ARTEFACT" "$NF_LEDGER_SUPERSEDED_BY" || return 1
  nf_ledger_init_series "$series_dir" || return 1

  if [[ -z "$NF_LEDGER_DOCUMENT_PATH" || -z "$NF_LEDGER_CONTENT_HASH" ||
        -z "$NF_LEDGER_PRIOR_STATE" || -z "$NF_LEDGER_NEW_STATE" ||
        -z "$NF_LEDGER_ACTOR" ]]; then
    NF_LEDGER_FAIL_REASON="missing_field"
    NF_LEDGER_FAIL_DETAIL="path, hash, prior state, new state, and actor are required"
    return 1
  fi

  timestamp="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  line="{\"path\":\"$(nf_ledger_json_escape "$NF_LEDGER_DOCUMENT_PATH")\",\"content_hash\":\"$(nf_ledger_json_escape "$NF_LEDGER_CONTENT_HASH")\",\"prior_state\":\"$(nf_ledger_json_escape "$NF_LEDGER_PRIOR_STATE")\",\"new_state\":\"$(nf_ledger_json_escape "$NF_LEDGER_NEW_STATE")\",\"timestamp\":\"${timestamp}\",\"actor\":\"$(nf_ledger_json_escape "$NF_LEDGER_ACTOR")\",\"confirmation_ref\":\"$(nf_ledger_json_escape "$NF_LEDGER_CONFIRMATION_REF")\",\"transaction_id\":\"$(nf_ledger_json_escape "$NF_LEDGER_TRANSACTION_ID")\",\"source_artefact\":\"$(nf_ledger_json_escape "$NF_LEDGER_SOURCE_ARTEFACT")\",\"superseded_by\":\"$(nf_ledger_json_escape "$NF_LEDGER_SUPERSEDED_BY")\"}"

  printf '%s\n' "$line" >> "$ledger" || return 1
  nf_ledger_write_seal "$series_dir"
}

nf_ledger_append_rejected() {
  local series_dir="$1"
  local document_path="$2"
  local actor="$3"
  local reason="$4"
  local ledger="${series_dir}/.forge/lifecycle.jsonl"
  local timestamp

  NF_LEDGER_FAIL_REASON=""
  NF_LEDGER_FAIL_DETAIL=""
  nf_ledger_require_utf8 "$document_path" "$actor" "$reason" || return 1
  nf_ledger_init_series "$series_dir" || return 1
  timestamp="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  printf '{"path":"%s","content_hash":"","prior_state":"","new_state":"","timestamp":"%s","actor":"%s","confirmation_ref":"","transaction_id":"","source_artefact":"","superseded_by":"","outcome":"rejected","reason":"%s","supported_operation":"promotion"}\n' \
    "$(nf_ledger_json_escape "$document_path")" \
    "$timestamp" \
    "$(nf_ledger_json_escape "$actor")" \
    "$(nf_ledger_json_escape "$reason")" >> "$ledger" || return 1
  nf_ledger_write_seal "$series_dir"
}

nf_ledger_latest_for_path() {
  local series_dir="$1"
  local document_path="$2"
  local ledger="${series_dir}/.forge/lifecycle.jsonl"
  local line path latest=""

  NF_LEDGER_LATEST_JSON=""
  NF_LEDGER_LATEST_HASH=""
  NF_LEDGER_LATEST_PRIOR_STATE=""
  NF_LEDGER_LATEST_STATE=""
  [[ -r "$ledger" ]] || return 1
  nf_ledger_verify_integrity "$series_dir" || return 1

  while IFS= read -r line; do
    [[ "$(nf_ledger_json_value "$line" outcome 2>/dev/null || true)" != "rejected" ]] || continue
    path="$(nf_ledger_json_value "$line" path)" || continue
    [[ "$path" == "$document_path" ]] && latest="$line"
  done < "$ledger"
  [[ -n "$latest" ]] || return 1

  NF_LEDGER_LATEST_JSON="$latest"
  NF_LEDGER_LATEST_HASH="$(nf_ledger_json_value "$latest" content_hash)"
  NF_LEDGER_LATEST_PRIOR_STATE="$(nf_ledger_json_value "$latest" prior_state)"
  NF_LEDGER_LATEST_STATE="$(nf_ledger_json_value "$latest" new_state)"
}

nf_ledger_reconcile() {
  local series_dir="$1"
  local document_path="$2"
  local front_matter_state="$3"

  NF_LEDGER_FRONT_MATTER_STATE="$front_matter_state"
  NF_LEDGER_RECORDED_STATE=""
  NF_LEDGER_RECORDED_HASH=""
  NF_LEDGER_CURRENT_HASH=""
  NF_LEDGER_RECONCILED_STATE=""
  NF_LEDGER_FAIL_REASON=""
  NF_LEDGER_FAIL_DETAIL=""

  if ! nf_ledger_latest_for_path "$series_dir" "$document_path"; then
    if [[ -z "$NF_LEDGER_FAIL_REASON" ]]; then
      NF_LEDGER_FAIL_REASON="ledger_entry_missing"
      NF_LEDGER_FAIL_DETAIL="no lifecycle ledger entry exists for ${document_path}"
    fi
    return 1
  fi
  NF_LEDGER_RECORDED_STATE="$NF_LEDGER_LATEST_STATE"
  NF_LEDGER_RECORDED_HASH="$NF_LEDGER_LATEST_HASH"

  # The hash is read whatever the states say, because the case this catches
  # is the one where they agree: a document altered in place keeps whatever
  # status it already carried, in its front matter and in the ledger alike,
  # so a reconciliation that only compared states would pass it.
  local absolute="${series_dir}/${document_path}"
  if [[ -f "$absolute" ]]; then
    NF_LEDGER_CURRENT_HASH="$(nf_sha256 "$absolute")" || NF_LEDGER_CURRENT_HASH=""
  fi

  if [[ "$front_matter_state" != "$NF_LEDGER_RECORDED_STATE" ]]; then
    NF_LEDGER_FAIL_REASON="state_disagreement"
    NF_LEDGER_FAIL_DETAIL="${document_path}: front matter is ${front_matter_state}; ledger is ${NF_LEDGER_RECORDED_STATE}; neither is preferred"
    return 1
  fi

  if [[ ! -f "$absolute" ]]; then
    NF_LEDGER_FAIL_REASON="document_missing"
    NF_LEDGER_FAIL_DETAIL="${document_path}: the ledger records it as ${NF_LEDGER_RECORDED_STATE} but no such file is there"
    return 1
  fi

  if [[ -z "$NF_LEDGER_CURRENT_HASH" ]]; then
    NF_LEDGER_FAIL_REASON="document_unreadable"
    NF_LEDGER_FAIL_DETAIL="${document_path}: could not be hashed for comparison against the ledger"
    return 1
  fi

  if [[ -n "$NF_LEDGER_RECORDED_HASH" && "$NF_LEDGER_CURRENT_HASH" != "$NF_LEDGER_RECORDED_HASH" ]]; then
    NF_LEDGER_FAIL_REASON="content_disagreement"
    NF_LEDGER_FAIL_DETAIL="${document_path}: content has changed since the ledger recorded it as ${NF_LEDGER_RECORDED_STATE}"
    return 1
  fi

  NF_LEDGER_RECONCILED_STATE="$front_matter_state"
}

nf_ledger_check_supersession() {
  local document_path="$1"
  local state="$2"
  local superseded_by="$3"

  NF_LEDGER_FAIL_REASON=""
  NF_LEDGER_FAIL_DETAIL=""
  if [[ "$state" == "superseded" && -z "$superseded_by" ]]; then
    NF_LEDGER_FAIL_REASON="dangling_supersession"
    NF_LEDGER_FAIL_DETAIL="${document_path} is superseded but has no superseded_by reference"
    return 1
  fi
}
