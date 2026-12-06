#!/usr/bin/env bash
# secrets.sh — single-store secret persistence and component availability
# Sourced by setup.sh. Requires platform.sh and jq.

NF_SECRET_DIR="${NF_SECRET_DIR:-${HOME}/.config/novel-forge}"
NF_SECRET_FILE="${NF_SECRET_FILE:-${NF_SECRET_DIR}/env}"
export NF_OPENAI_SECRET_STATUS="skipped"
export NF_SECRET_VALIDATION_REASON=""

nf_secret_store_ensure() {
  local corrected=false mode

  if [[ -d "$NF_SECRET_DIR" ]]; then
    mode="$(nf_file_mode "$NF_SECRET_DIR")"
    [[ "$mode" == 700 ]] || corrected=true
  fi
  mkdir -p "$NF_SECRET_DIR" || return 1
  chmod 700 "$NF_SECRET_DIR" || return 1

  if [[ -f "$NF_SECRET_FILE" ]]; then
    mode="$(nf_file_mode "$NF_SECRET_FILE")"
    [[ "$mode" == 600 ]] || corrected=true
  else
    : > "$NF_SECRET_FILE" || return 1
  fi
  chmod 600 "$NF_SECRET_FILE" || return 1

  if [[ "$corrected" == true ]]; then
    log_warn "Restricted permissions on the Novel Forge secret store to the owning user."
  fi
}

nf_secret_key_valid() {
  [[ "$1" =~ ^[A-Z][A-Z0-9_]*$ ]]
}

nf_secret_value_valid() {
  [[ "$1" != *$'\n'* && "$1" =~ ^[-A-Za-z0-9_./:+]*$ ]]
}

nf_secret_get() {
  local key="$1"

  nf_secret_key_valid "$key" || return 1
  [[ -f "$NF_SECRET_FILE" ]] || return 1
  awk -v key="$key" 'index($0, key "=") == 1 {
    print substr($0, length(key) + 2)
    found=1
    exit
  }
  END { if (!found) exit 1 }' "$NF_SECRET_FILE"
}

nf_secret_write() {
  local key="$1" value="$2" current staged

  if ! nf_secret_key_valid "$key" || ! nf_secret_value_valid "$value"; then
    log_error "Cannot store ${key}: its format is not valid for the service environment."
    return 1
  fi
  nf_secret_store_ensure || return 1
  current="$(nf_secret_get "$key")" || current=""
  [[ "$current" == "$value" ]] && return 0

  staged="${NF_SECRET_FILE}.write.$$"
  awk -v key="$key" -v value="$value" '
    index($0, key "=") == 1 {
      if (!written) print key "=" value
      written=1
      next
    }
    { print }
    END { if (!written) print key "=" value }
  ' "$NF_SECRET_FILE" > "$staged" || {
    rm -f "$staged"
    return 1
  }
  chmod 600 "$staged" || {
    rm -f "$staged"
    return 1
  }
  mv "$staged" "$NF_SECRET_FILE"
}

nf_secret_remove() {
  local key="$1" staged

  nf_secret_key_valid "$key" || return 1
  [[ -f "$NF_SECRET_FILE" ]] || return 0
  staged="${NF_SECRET_FILE}.remove.$$"
  awk -v key="$key" 'index($0, key "=") != 1 { print }' \
    "$NF_SECRET_FILE" > "$staged" || {
    rm -f "$staged"
    return 1
  }
  chmod 600 "$staged" || {
    rm -f "$staged"
    return 1
  }
  mv "$staged" "$NF_SECRET_FILE"

  case "$key" in
    OPENAI_API_KEY)
      nf_disable_mcp_server graphiti-memory
      ;;
  esac
}

nf_secret_mask() {
  local value="$1" length
  length=${#value}
  if [[ $length -le 4 ]]; then
    printf '%s\n' '****'
  else
    printf '****%s\n' "${value:$((length - 4)):4}"
  fi
}

nf_secret_collect() {
  local key="$1" question="$2" result_var="$3"
  local stored entered=""

  stored="$(nf_secret_get "$key")" || stored=""
  if [[ -n "$stored" ]]; then
    log_ok "${key} is stored as $(nf_secret_mask "$stored")"
    if [[ ! -t 0 ]] || prompt_yes_no "Reuse the stored ${key}?"; then
      printf -v "$result_var" '%s' "$stored"
      return 0
    fi
  fi

  prompt_secret "$question" entered
  if [[ -z "$entered" ]]; then
    nf_secret_remove "$key" || return 1
    printf -v "$result_var" '%s' ""
    log_warn "${key} was skipped; its dependent component is disabled."
    return 0
  fi
  nf_secret_write "$key" "$entered" || return 1
  printf -v "$result_var" '%s' "$entered"
  log_ok "${key} saved in the protected Novel Forge secret store"
}

nf_shell_secret_value() {
  local key="$1" line value

  [[ -f "$NF_SHELL_CONFIG" ]] || return 1
  line="$(awk -v key="$key" '
    /^# Novel Forge API keys$/ { owned=1; next }
    index($0, "export " key "=") == 1 {
      print
      exit
    }
    { owned=0 }
  ' "$NF_SHELL_CONFIG")"
  [[ -n "$line" ]] || return 1
  value="${line#*=}"
  if [[ "$value" == \"*\" ]]; then
    value="${value#\"}"
    value="${value%\"}"
  elif [[ "$value" == \'*\' ]]; then
    value="${value#\'}"
    value="${value%\'}"
  fi
  nf_secret_value_valid "$value" || return 1
  printf '%s\n' "$value"
}

nf_import_shell_secrets() {
  local value stored

  value="$(nf_shell_secret_value OPENAI_API_KEY)" || return 0
  stored="$(nf_secret_get OPENAI_API_KEY)" || stored=""
  if [[ -z "$stored" ]]; then
    nf_secret_write OPENAI_API_KEY "$value" || return 1
    log_info "Migrated OPENAI_API_KEY into the protected Novel Forge secret store."
  fi
}

nf_unowned_shell_secret_lines() {
  local key="$1"

  [[ -f "$NF_SHELL_CONFIG" ]] || return 0
  awk -v key="$key" '
    /^# Novel Forge API keys$/ { owned=1; next }
    index($0, "export " key "=") == 1 {
      if (!owned) print NR
      owned=0
      next
    }
    { owned=0 }
  ' "$NF_SHELL_CONFIG"
}

nf_cleanup_shell_secrets() {
  local suspected staged

  [[ -f "$NF_SHELL_CONFIG" ]] || return 0
  suspected="$(nf_unowned_shell_secret_lines OPENAI_API_KEY)"
  if [[ -n "$suspected" ]]; then
    log_warn "Possible obsolete OPENAI_API_KEY exports remain at ${NF_SHELL_CONFIG} line(s) ${suspected//$'\n'/, }."
    log_warn "They were not positively identified as Novel Forge lines, so the file was left unchanged."
    return 0
  fi

  staged="${NF_SHELL_CONFIG}.novel-forge.$$"
  awk '
    /^# Novel Forge API keys$/ {
      marker=$0
      following=""
      if ((getline following) > 0 && following ~ /^export OPENAI_API_KEY=/) next
      print marker
      if (following != "") print following
      next
    }
    { print }
  ' "$NF_SHELL_CONFIG" > "$staged" || {
    rm -f "$staged"
    return 1
  }
  mv "$staged" "$NF_SHELL_CONFIG"
}
