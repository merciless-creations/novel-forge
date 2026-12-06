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
NF_LEDGER_RECONCILED_STATE=""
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

nf_ledger_init_series() {
  local series_dir="$1"
  local forge_dir="${series_dir}/.forge"
  local ignore_file="${series_dir}/.gitignore"

  mkdir -p "$forge_dir" || return 1
  [[ -e "${forge_dir}/lifecycle.jsonl" ]] || : > "${forge_dir}/lifecycle.jsonl"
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
}

nf_ledger_append() {
  local series_dir="$1"
  local ledger="${series_dir}/.forge/lifecycle.jsonl"
  local timestamp line

  NF_LEDGER_FAIL_REASON=""
  NF_LEDGER_FAIL_DETAIL=""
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

  printf '%s\n' "$line" >> "$ledger"
}

nf_ledger_append_rejected() {
  local series_dir="$1"
  local document_path="$2"
  local actor="$3"
  local reason="$4"
  local ledger="${series_dir}/.forge/lifecycle.jsonl"
  local timestamp

  nf_ledger_init_series "$series_dir" || return 1
  timestamp="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  printf '{"path":"%s","content_hash":"","prior_state":"","new_state":"","timestamp":"%s","actor":"%s","confirmation_ref":"","transaction_id":"","source_artefact":"","superseded_by":"","outcome":"rejected","reason":"%s","supported_operation":"promotion"}\n' \
    "$(nf_ledger_json_escape "$document_path")" \
    "$timestamp" \
    "$(nf_ledger_json_escape "$actor")" \
    "$(nf_ledger_json_escape "$reason")" >> "$ledger"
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

nf_ledger_assert_append_only() {
  local series_dir="$1"
  local candidate="$2"
  local ledger="${series_dir}/.forge/lifecycle.jsonl"
  local ledger_size candidate_size

  NF_LEDGER_FAIL_REASON=""
  NF_LEDGER_FAIL_DETAIL=""
  [[ -f "$ledger" && -f "$candidate" ]] || return 1
  ledger_size="$(nf_file_size "$ledger")" || return 1
  candidate_size="$(nf_file_size "$candidate")" || return 1

  if [[ "$candidate_size" -lt "$ledger_size" ]] ||
     ! dd if="$candidate" bs=1 count="$ledger_size" 2>/dev/null | cmp -s - "$ledger"; then
    NF_LEDGER_FAIL_REASON="rewrite_rejected"
    NF_LEDGER_FAIL_DETAIL="lifecycle ledger candidates may only append complete lines"
    return 1
  fi
}

nf_ledger_reconcile() {
  local series_dir="$1"
  local document_path="$2"
  local front_matter_state="$3"

  NF_LEDGER_FRONT_MATTER_STATE="$front_matter_state"
  NF_LEDGER_RECORDED_STATE=""
  NF_LEDGER_RECONCILED_STATE=""
  NF_LEDGER_FAIL_REASON=""
  NF_LEDGER_FAIL_DETAIL=""

  if ! nf_ledger_latest_for_path "$series_dir" "$document_path"; then
    NF_LEDGER_FAIL_REASON="ledger_entry_missing"
    NF_LEDGER_FAIL_DETAIL="no lifecycle ledger entry exists for ${document_path}"
    return 1
  fi
  NF_LEDGER_RECORDED_STATE="$NF_LEDGER_LATEST_STATE"

  if [[ "$front_matter_state" != "$NF_LEDGER_RECORDED_STATE" ]]; then
    NF_LEDGER_FAIL_REASON="state_disagreement"
    NF_LEDGER_FAIL_DETAIL="${document_path}: front matter is ${front_matter_state}; ledger is ${NF_LEDGER_RECORDED_STATE}; neither is preferred"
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
