#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  NF_FAKE_SERVER="${NF_TEST_TMP}/mcp-server"
  NF_SECRET_FILE="${HOME}/.config/novel-forge/env"
  mkdir -p "$(dirname "$NF_SECRET_FILE")"
}

teardown() {
  nf_sandbox_teardown
}

write_healthy_server() {
  cat > "$NF_FAKE_SERVER" <<'STUB'
#!/usr/bin/env bash
[[ "${HEALTH_TOKEN:-}" == service-environment ]] || exit 9
IFS= read -r initialize
IFS= read -r initialized
IFS= read -r tools
printf '%s\n' '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2024-11-05","capabilities":{},"serverInfo":{"name":"fake","version":"1"}}}'
printf '%s\n' '{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"lookup"}]}}'
STUB
  chmod +x "$NF_FAKE_SERVER"
}

run_health_check() {
  run env HOME="$HOME" NF_TEST_SETUP="$NF_SETUP" \
    NF_TEST_SERVER="$NF_FAKE_SERVER" NF_SECRET_FILE="$NF_SECRET_FILE" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      NF_VERIFICATION_TIMEOUT=2
      nf_mcp_health_check "Fixture" "$NF_TEST_SERVER"
    '
}

@test "MCP health verification completes a handshake and enumerates tools using the service environment" {
  write_healthy_server
  printf 'HEALTH_TOKEN=service-environment\n' > "$NF_SECRET_FILE"

  run_health_check

  [ "$status" -eq 0 ]
  [[ "$output" == *"handshake and tool enumeration verified"* ]]
}

@test "MCP health verification reports captured server errors" {
  cat > "$NF_FAKE_SERVER" <<'STUB'
#!/usr/bin/env bash
echo "fixture server could not import its dependency" >&2
exit 7
STUB
  chmod +x "$NF_FAKE_SERVER"

  run_health_check

  [ "$status" -ne 0 ]
  [[ "$output" == *"fixture server could not import its dependency"* ]]
}

@test "a failed selected MCP health check disables that server in generated configuration" {
  mkdir -p "${HOME}/.local/share/mcp-servers/graphiti/mcp_server/.venv/bin" "$NF_NOVELS_DIR"
  cat > "${HOME}/.local/share/mcp-servers/graphiti/mcp_server/.venv/bin/python" <<'STUB'
#!/usr/bin/env bash
echo "graphiti startup failed" >&2
exit 1
STUB
  chmod +x "${HOME}/.local/share/mcp-servers/graphiti/mcp_server/.venv/bin/python"
  printf '{"mcp":{"graphiti-memory":{"enabled":true}}}\n' > "${NF_NOVELS_DIR}/opencode.json"

  run env HOME="$HOME" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    NF_WITH_GRAPHITI=true
    NF_VERIFICATION_TIMEOUT=2
    nf_verify_graphiti
  '

  [ "$status" -ne 0 ]
  [ "$(jq -r '.mcp["graphiti-memory"].enabled' "${NF_NOVELS_DIR}/opencode.json")" = false ]
}

@test "a declined MCP component is skipped without starting a server" {
  run env HOME="$HOME" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    NF_WITH_GRAPHITI=false
    nf_verify_graphiti
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"skipped (not selected)"* ]]
}

@test "a managed service that cannot start is reported failed with manager output" {
  local fake_bin="${NF_TEST_TMP}/bin"
  mkdir -p "$fake_bin"
  cat > "${fake_bin}/systemctl" <<'STUB'
#!/usr/bin/env bash
if [[ "$2" == start ]]; then
  echo "unit entered failed state" >&2
  exit 1
fi
exit 1
STUB
  chmod +x "${fake_bin}/systemctl"

  run env HOME="$HOME" PATH="${fake_bin}:${PATH}" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    NF_SERVICE_MANAGER=systemd
    nf_verify_managed_services
  '

  [ "$status" -ne 0 ]
  [[ "$output" == *"unit entered failed state"* ]]
}
