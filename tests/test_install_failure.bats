#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  NF_FAKE_BIN="${NF_TEST_TMP}/bin"
  NF_FAKE_UV="${NF_FAKE_BIN}/uv"
  mkdir -p "${NF_FAKE_BIN}"
  write_fake_uv
}

teardown() {
  nf_sandbox_teardown
}

# The stub reads NF_TEST_EXPORT_OK and NF_TEST_PIP_OK from the environment so a
# single script can play both the total failure and the fallback success.
write_fake_uv() {
  cat > "${NF_FAKE_UV}" <<'STUB'
#!/usr/bin/env bash
subcommand="$1"
shift

case "$subcommand" in
  venv)
    mkdir -p "${1}/bin"
    printf '%s\n' '#!/usr/bin/env bash' > "${1}/bin/python"
    chmod +x "${1}/bin/python"
    exit 0
    ;;
  sync)
    echo "uv-stub: lockfile does not match pyproject.toml" >&2
    exit 2
    ;;
  export)
    if [[ -z "${NF_TEST_EXPORT_OK:-}" ]]; then
      echo "uv-stub: no lockfile available to export" >&2
      exit 2
    fi
    while [[ $# -gt 0 ]]; do
      if [[ "$1" == "--output-file" ]]; then
        printf 'example==1.0.0 --hash=sha256:0\n' > "$2"
        exit 0
      fi
      shift
    done
    exit 1
    ;;
  pip)
    if [[ -z "${NF_TEST_PIP_OK:-}" ]]; then
      echo "uv-stub: hash mismatch for example==1.0.0" >&2
      exit 2
    fi
    exit 0
    ;;
esac
exit 0
STUB
  chmod +x "${NF_FAKE_UV}"
}

install_graphiti_in_sandbox() {
  mkdir -p "${HOME}/.local/share/mcp-servers/graphiti/mcp_server"
  run env HOME="${HOME}" PATH="${NF_FAKE_BIN}:${PATH}" \
    NF_UV="${NF_FAKE_UV}" NF_TEST_SETUP="${NF_SETUP}" \
    NF_TEST_EXPORT_OK="${NF_TEST_EXPORT_OK:-}" NF_TEST_PIP_OK="${NF_TEST_PIP_OK:-}" \
    bash -c '
      set --
      source "${NF_TEST_SETUP}"
      install_graphiti_dependencies_action
      printf "STRATEGY=%s\n" "${NF_INSTALL_STRATEGY}"
    '
}

@test "Graphiti reports failure when every installation strategy is exhausted" {
  install_graphiti_in_sandbox

  [ "$status" -ne 0 ]
  [[ "$output" == *"failed with both locked installation strategies"* ]]
}

@test "an exhausted install prints no success indicator for that component" {
  install_graphiti_in_sandbox

  [ "$status" -ne 0 ]
  [[ "$output" != *"Graphiti Memory MCP installed"* ]]
  [[ "$output" != *"installation strategy:"* ]]
}

@test "a failed install surfaces the underlying command's error output" {
  install_graphiti_in_sandbox

  [[ "$output" == *"lockfile does not match pyproject.toml"* ]]
  [[ "$output" == *"no lockfile available to export"* ]]
}

@test "a failure in the last strategy surfaces that strategy's error" {
  NF_TEST_EXPORT_OK=1 install_graphiti_in_sandbox

  [ "$status" -ne 0 ]
  [[ "$output" == *"hash mismatch for example==1.0.0"* ]]
  [[ "$output" != *"Graphiti Memory MCP installed"* ]]
}

@test "a failed install states an actionable next step" {
  install_graphiti_in_sandbox

  [[ "$output" == *"re-run setup"* ]]
}

@test "Graphiti names the fallback strategy that installed its dependencies" {
  NF_TEST_EXPORT_OK=1 NF_TEST_PIP_OK=1 install_graphiti_in_sandbox

  [ "$status" -eq 0 ]
  [[ "$output" == *"STRATEGY=uv pip with exported lockfile"* ]]
  [[ "$output" == *"uv sync failed; trying locked uv pip installation"* ]]
}

@test "the exported requirements file is not left behind on either path" {
  local locked="${HOME}/.local/share/mcp-servers/graphiti/mcp_server/.novel-forge-requirements.txt"

  NF_TEST_EXPORT_OK=1 NF_TEST_PIP_OK=1 install_graphiti_in_sandbox
  [ "$status" -eq 0 ]
  [ ! -e "$locked" ]

  NF_TEST_EXPORT_OK=1 install_graphiti_in_sandbox
  [ "$status" -ne 0 ]
  [ ! -e "$locked" ]
}
