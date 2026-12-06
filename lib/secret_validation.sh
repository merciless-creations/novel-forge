#!/usr/bin/env bash
# secret_validation.sh — provider checks and secret configuration outcomes
# Sourced by setup.sh. Requires secrets.sh, platform.sh, curl, and jq.

nf_provider_reason() {
  local body_file="$1" fallback="$2" reason

  reason="$(jq -r '.error.message // empty' "$body_file" 2> /dev/null)" || reason=""
  printf '%s\n' "${reason:-$fallback}"
}

nf_validate_openai_secret() {
  local value="$1" work_dir body_file http_code status=0 reason

  work_dir="${TMPDIR:-/tmp}/novel-forge-secret.$$"
  body_file="${work_dir}/response.json"
  mkdir -p "$work_dir"
  http_code="$(curl --silent --show-error --connect-timeout 10 --max-time 20 \
    --output "$body_file" --write-out '%{http_code}' \
    --header "Authorization: Bearer ${value}" \
    https://api.openai.com/v1/models)" || status=$?

  if [[ $status -ne 0 ]]; then
    NF_SECRET_VALIDATION_REASON="provider unreachable"
    rm -rf -- "$work_dir"
    return 2
  fi
  case "$http_code" in
    2??)
      NF_SECRET_VALIDATION_REASON=""
      rm -rf -- "$work_dir"
      return 0
      ;;
    5??)
      NF_SECRET_VALIDATION_REASON="provider unreachable (HTTP ${http_code})"
      rm -rf -- "$work_dir"
      return 2
      ;;
    *)
      reason="$(nf_provider_reason "$body_file" "provider rejected the request (HTTP ${http_code})")"
      NF_SECRET_VALIDATION_REASON="${reason//$value/[redacted]}"
      rm -rf -- "$work_dir"
      return 1
      ;;
  esac
}

nf_validate_secret() {
  local key="$1" value="$2" status=0

  case "$key" in
    OPENAI_API_KEY)
      nf_validate_openai_secret "$value" || status=$?
      ;;
    *)
      NF_SECRET_VALIDATION_REASON="no validator available"
      return 3
      ;;
  esac

  case "$status" in
    0) log_ok "${key} verified" ;;
    1) log_error "${key} was rejected: ${NF_SECRET_VALIDATION_REASON}" ;;
    2) log_warn "${key} is stored but unverified because the provider is unreachable." ;;
  esac
  return "$status"
}

nf_configure_openai_secret() {
  local value status=0

  nf_secret_collect OPENAI_API_KEY "Enter your OpenAI API key (sk-...)" value || return 1
  if [[ -z "$value" ]]; then
    export NF_OPENAI_SECRET_STATUS="skipped"
    export NF_WITH_GRAPHITI=false
    return 0
  fi

  nf_validate_secret OPENAI_API_KEY "$value" || status=$?
  case "$status" in
    0)
      export NF_OPENAI_SECRET_STATUS="verified"
      export OPENAI_API_KEY="$value"
      ;;
    1)
      export NF_OPENAI_SECRET_STATUS="rejected"
      if [[ -t 0 ]] && prompt_yes_no "Re-enter OPENAI_API_KEY?"; then
        nf_secret_remove OPENAI_API_KEY || return 1
        nf_configure_openai_secret
        return $?
      fi
      log_warn "Skipping Graphiti because OPENAI_API_KEY was rejected."
      nf_secret_remove OPENAI_API_KEY || return 1
      export NF_WITH_GRAPHITI=false
      return 1
      ;;
    2)
      export NF_OPENAI_SECRET_STATUS="unverified"
      export OPENAI_API_KEY="$value"
      ;;
    3)
      export NF_OPENAI_SECRET_STATUS="skipped"
      ;;
  esac
}
