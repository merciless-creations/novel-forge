#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  NF_FAKE_SERVER="${NF_TEST_TMP}/mcp-server"
  NF_SECRET_FILE="${HOME}/.config/novel-forge/env"
  mkdir -p "$(dirname "$NF_SECRET_FILE")"
  export NF_SERVICE_SETTLE_TIMEOUT=0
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

@test "the settle loop catches a systemd unit that reports active once then inactive" {
  local fake_bin="${NF_TEST_TMP}/bin"
  local calls="${NF_TEST_TMP}/is-active-calls"
  mkdir -p "$fake_bin"
  : > "$calls"
  cat > "${fake_bin}/systemctl" <<STUB
#!/usr/bin/env bash
case "\$2" in
  start) exit 0 ;;
  is-active)
    printf 'x' >> "$calls"
    count=\$(wc -c < "$calls")
    [[ "\$count" -eq 1 ]] && exit 0
    exit 3
    ;;
  status)
    echo "novel-forge-watcher.service: failed (Result: exit-code)" >&2
    exit 3
    ;;
  *) exit 0 ;;
esac
STUB
  chmod +x "${fake_bin}/systemctl"

  run env HOME="$HOME" PATH="${fake_bin}:${PATH}" NF_TEST_SETUP="$NF_SETUP" \
    NF_SERVICE_SETTLE_TIMEOUT=4 NF_SERVICE_SETTLE_INTERVAL=1 bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      NF_SERVICE_MANAGER=systemd
      nf_verify_managed_services
    '

  [ "$status" -ne 0 ]
  [[ "$output" == *"did not stay active"* ]]
  [[ "$output" == *"failed (Result: exit-code)"* ]]
  # Exactly two is-active polls: the loop must fail the moment the second
  # poll reports inactive, not keep polling out to the full settle window.
  [ "$(wc -c < "$calls")" -eq 2 ]
}

@test "the launchd settle loop catches a job that reports a PID once then exits nonzero" {
  local fake_bin="${NF_TEST_TMP}/bin"
  local calls="${NF_TEST_TMP}/list-calls"
  mkdir -p "$fake_bin"
  : > "$calls"
  cat > "${fake_bin}/launchctl" <<STUB
#!/usr/bin/env bash
case "\$1" in
  load) exit 0 ;;
  list)
    printf 'x' >> "$calls"
    # BSD wc (macOS) pads this count with leading spaces, unlike GNU wc; a
    # bare case match on that string missed every arm here and fell through
    # to the default every time, the same way the sibling systemd stub two
    # tests up avoids it with "-eq" instead of a case. Arithmetic expansion
    # normalizes either form before the match.
    count=\$(wc -c < "$calls")
    case \$((count)) in
      1) exit 1 ;;
      2) printf '{\n\t"PID" = 4242;\n};\n'; exit 0 ;;
      *) printf '{\n\t"LastExitStatus" = 1;\n};\n'; exit 0 ;;
    esac
    ;;
  *) exit 1 ;;
esac
STUB
  chmod +x "${fake_bin}/launchctl"

  run env HOME="$HOME" PATH="${fake_bin}:${PATH}" NF_TEST_SETUP="$NF_SETUP" \
    NF_SERVICE_SETTLE_TIMEOUT=4 NF_SERVICE_SETTLE_INTERVAL=1 bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      NF_SERVICE_MANAGER=launchd
      NF_SERVICE_DIR="$HOME/Library/LaunchAgents"
      nf_verify_managed_services
    '

  [ "$status" -ne 0 ]
  [[ "$output" == *"did not stay running"* ]]
  # One pre-check (not yet loaded), one poll that sees the PID, one poll that
  # finds it gone with a nonzero LastExitStatus — the loop must stop there.
  [ "$(wc -c < "$calls")" -eq 3 ]
}

@test "the launchd settle loop rejects a job that loads but is never once alive" {
  local fake_bin="${NF_TEST_TMP}/bin"
  mkdir -p "$fake_bin"
  cat > "${fake_bin}/launchctl" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  load) exit 0 ;;
  list) printf '{\n\t"LastExitStatus" = 1;\n};\n'; exit 0 ;;
  *) exit 1 ;;
esac
STUB
  chmod +x "${fake_bin}/launchctl"

  run env HOME="$HOME" PATH="${fake_bin}:${PATH}" NF_TEST_SETUP="$NF_SETUP" \
    NF_SERVICE_SETTLE_TIMEOUT=2 NF_SERVICE_SETTLE_INTERVAL=1 bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      NF_SERVICE_MANAGER=launchd
      NF_SERVICE_DIR="$HOME/Library/LaunchAgents"
      nf_verify_managed_services
    '

  [ "$status" -ne 0 ]
  [[ "$output" == *"did not stay running"* ]]
  [[ "$output" != *"is running"* ]]
}

@test "verification fails when the service is up but no editor answers the port" {
  local fake_bin="${NF_TEST_TMP}/bin"
  mkdir -p "$fake_bin"
  cat > "${fake_bin}/systemctl" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
  cat > "${fake_bin}/curl" <<'STUB'
#!/usr/bin/env bash
printf '000'
exit 0
STUB
  chmod +x "${fake_bin}/systemctl" "${fake_bin}/curl"

  run env HOME="$HOME" PATH="${fake_bin}:${PATH}" NF_TEST_SETUP="$NF_SETUP" \
    NF_SERVICE_SETTLE_TIMEOUT=0 NF_SURFACE_READY_TIMEOUT=0 bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      NF_SERVICE_MANAGER=systemd
      NF_OPENCODE_PORT=4096
      NF_OPENCODE_SERVICE_DIR="$HOME/none"
      nf_verify_managed_services
    '

  [ "$status" -ne 0 ]
  [[ "$output" == *"No editor answered"* ]]
  [[ "$output" == *"4096"* ]]
}

@test "verification accepts any HTTP answer from the editor port" {
  local fake_bin="${NF_TEST_TMP}/bin"
  mkdir -p "$fake_bin"
  cat > "${fake_bin}/systemctl" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
  cat > "${fake_bin}/curl" <<'STUB'
#!/usr/bin/env bash
printf '404'
exit 0
STUB
  chmod +x "${fake_bin}/systemctl" "${fake_bin}/curl"

  run env HOME="$HOME" PATH="${fake_bin}:${PATH}" NF_TEST_SETUP="$NF_SETUP" \
    NF_SERVICE_SETTLE_TIMEOUT=0 NF_SURFACE_READY_TIMEOUT=0 bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      NF_SERVICE_MANAGER=systemd
      NF_OPENCODE_PORT=7777
      NF_OPENCODE_SERVICE_DIR="$HOME/none"
      nf_verify_managed_services
    '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Editor surface is answering"* ]]
  [[ "$output" == *"7777"* ]]
}
