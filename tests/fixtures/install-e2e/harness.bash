#!/usr/bin/env bash
# External-boundary harness for setup.sh integration tests. Installer orchestration,
# deployment, verification, migration, marker, and uninstall logic remain real.
# shellcheck disable=SC2034

nf_e2e_write_commands() {
  mkdir -p "$NF_E2E_BIN"

  cat > "${NF_E2E_BIN}/opencode" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  --version)
    echo '1.19.3'
    ;;
  auth)
    if [[ "${NF_E2E_REVIEW_MODE:-success}" == missing-provider ]]; then
      echo '0 credentials'
    else
      echo '1 credentials'
    fi
    ;;
  models)
    echo 'opencode/free-model'
    if [[ "${NF_E2E_REVIEW_MODE:-success}" != missing-provider ]]; then
      echo 'fixture-provider/fixture-model'
    fi
    ;;
  run)
    if [[ "${NF_E2E_REVIEW_MODE:-success}" == missing-provider ]]; then
      echo 'No provider configured' >&2
      exit 1
    fi
    fixture=""
    model=""
    shift
    while [[ $# -gt 0 ]]; do
      if [[ "$1" == --file ]]; then
        fixture="$2"
        shift 2
      elif [[ "$1" == --model ]]; then
        model="$2"
        shift 2
      else
        shift
      fi
    done
    case "$model" in
      ''|opencode/*)
        echo 'review must name a credential-backed model, not a free built-in' >&2
        exit 4
        ;;
    esac
    [[ -f "$fixture" && "$fixture" == */fixtures/review/chapter.md ]] || {
      echo 'bundled review fixture was not supplied' >&2
      exit 3
    }
    printf '%s\n' "$fixture" > "${HOME}/.e2e-review-fixture"
    printf '%s\n' '{"type":"text","part":{"text":"NOVEL_FORGE_REVIEW_RESULT {\"provider\":\"fixture-provider\",\"model\":\"fixture-model\",\"findings\":[{\"severity\":\"warning\"}]}"}}'
    ;;
  web) exit 0 ;;
esac
STUB

  cat > "${NF_E2E_BIN}/systemctl" <<'STUB'
#!/usr/bin/env bash
state="${HOME}/.e2e-systemd"
mkdir -p "$state"
[[ "${1:-}" == --user ]] && shift
action="${1:-}"
shift || :
case "$action" in
  daemon-reload) exit 0 ;;
  enable)
    touch "${state}/${1}.enabled"
    ;;
  start)
    touch "${state}/${1}.active"
    ;;
  is-active)
    [[ "${1:-}" == --quiet ]] && shift
    [[ -e "${state}/${1}.active" ]]
    ;;
  disable)
    [[ "${1:-}" == --now ]] && shift
    rm -f "${state}/${1}.active" "${state}/${1}.enabled"
    ;;
  status)
    [[ -e "${state}/${1}.active" ]]
    ;;
  *) exit 0 ;;
esac
STUB

  cat > "${NF_E2E_BIN}/launchctl" <<'STUB'
#!/usr/bin/env bash
state="${HOME}/.e2e-launchd"
log="${HOME}/.e2e-launchd.log"
mkdir -p "$state"
printf '%s\n' "$*" >> "$log"
case "${1:-}" in
  list) [[ -e "${state}/${2}" ]] ;;
  load)
    service="$(basename "$2" .plist)"
    touch "${state}/${service}"
    ;;
  unload)
    service="$(basename "$2" .plist)"
    rm -f "${state}/${service}"
    ;;
  *) exit 1 ;;
esac
STUB

  cat > "${NF_E2E_BIN}/docker" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  ps)
    [[ -e "${HOME}/.e2e-falkordb" ]] && echo 'fixture-container'
    ;;
  rm)
    rm -f "${HOME}/.e2e-falkordb"
    ;;
  *) exit 0 ;;
esac
STUB

  cat > "${NF_E2E_BIN}/python3" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  */ai_writers_workshop/mcp_server/server.py) exec bash "$@" ;;
  *) exec /usr/bin/python3 "$@" ;;
esac
STUB

  chmod +x "${NF_E2E_BIN}/opencode" "${NF_E2E_BIN}/systemctl" \
    "${NF_E2E_BIN}/launchctl" "${NF_E2E_BIN}/docker" "${NF_E2E_BIN}/python3"
}

nf_e2e_write_mcp_server() {
  local server="${NF_WRITERS_WORKSHOP_DIR}/mcp_server/server.py"
  mkdir -p "$(dirname "$server")"
  cat > "$server" <<'STUB'
#!/usr/bin/env bash
if [[ "${NF_E2E_MCP_MODE:-healthy}" == failed ]]; then
  echo 'fixture MCP startup failure' >&2
  exit 7
fi
IFS= read -r initialize
IFS= read -r initialized
IFS= read -r tools
printf '%s\n' '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2024-11-05","capabilities":{},"serverInfo":{"name":"fixture","version":"1"}}}'
printf '%s\n' '{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"fixture-tool"}]}}'
STUB
  chmod +x "$server"
}

nf_e2e_prepare() {
  nf_e2e_write_commands

  NF_OPENCODE="${NF_E2E_BIN}/opencode"
  NF_OS="${NF_E2E_PLATFORM:-linux}"
  if [[ "$NF_OS" == macos ]]; then
    NF_SERVICE_MANAGER=launchd
    NF_SERVICE_DIR="${HOME}/Library/LaunchAgents"
    NF_SHELL_CONFIG="${HOME}/.zshrc"
  else
    NF_SERVICE_MANAGER=systemd
    NF_SERVICE_DIR="${HOME}/.config/systemd/user"
    NF_SHELL_CONFIG="${HOME}/.bashrc"
  fi
  nf_resolve_paths

  sed_i() {
    local expression="$1"
    local file="$2"
    local tmp="${file}.sed.$$"

    sed "$expression" "$file" > "$tmp" && mv "$tmp" "$file"
  }
  preflight() { :; }
  resolve_optional_components() { :; }
  install_system_deps() { :; }
  install_validator() {
    mkdir -p "$(dirname "$NF_VALIDATOR_BIN")"
    printf '%s\n' '#!/usr/bin/env bash' 'exit 0' > "$NF_VALIDATOR_BIN"
    chmod +x "$NF_VALIDATOR_BIN"
  }
  check_validator_install() { [[ -x "$NF_VALIDATOR_BIN" ]]; }
  install_mcp_servers() {
    if [[ "$NF_WITH_GRAPHITI" == true ]]; then
      NF_GRAPHITI_INSTALL_STATE=installed
    fi
    if [[ "$NF_WITH_WRITERS_WORKSHOP" == true ]]; then
      nf_e2e_write_mcp_server
      NF_WRITERS_WORKSHOP_INSTALL_STATE=installed
    fi
  }
  configure_git_identity() {
    git -C "$NF_NOVELS_DIR" config user.name 'E2E Author'
    git -C "$NF_NOVELS_DIR" config user.email 'author@example.invalid'
  }
  prompt_yes_no() { [[ "${NF_E2E_CONFIRM:-yes}" == yes ]]; }
  is_removable_installer_dir() { return 1; }
}
