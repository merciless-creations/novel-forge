#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  NF_FAKE_BIN="${NF_TEST_TMP}/bin"
  mkdir -p "${NF_FAKE_BIN}"
}

teardown() {
  nf_sandbox_teardown
}

write_failing_uv() {
  printf '%s\n' '#!/usr/bin/env bash' 'echo "uv strategy failed" >&2' 'exit 41' > "${NF_FAKE_BIN}/uv"
  chmod +x "${NF_FAKE_BIN}/uv"
}

write_failing_python() {
  printf '%s\n' '#!/usr/bin/env bash' 'echo "pip strategy failed" >&2' 'exit 42' > "${NF_FAKE_BIN}/python3"
  chmod +x "${NF_FAKE_BIN}/python3"
}

write_installing_python() {
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'mkdir -p "${HOME}/.local/bin"' \
    ': > "${HOME}/.local/bin/mem0-mcp-server"' \
    'chmod +x "${HOME}/.local/bin/mem0-mcp-server"' > "${NF_FAKE_BIN}/python3"
  chmod +x "${NF_FAKE_BIN}/python3"
}

run_mem0_install() {
  run env PATH="${NF_FAKE_BIN}:${PATH}" HOME="${HOME}" NF_TEST_SETUP="${NF_SETUP}" bash -c '
    set --
    source "${NF_TEST_SETUP}"
    install_mem0_component
  '
}

@test "Mem0 reports failure without a success indicator when every strategy fails" {
  write_failing_uv
  write_failing_python

  run_mem0_install

  [ "$status" -ne 0 ]
  [[ "$output" == *"uv strategy failed"* ]]
  [[ "$output" == *"pip strategy failed"* ]]
  [[ "$output" == *"Mem0 MCP failed with both package installation strategies"* ]]
  [[ "$output" != *"✓ Mem0 MCP installed"* ]]
}

@test "Mem0 reports the fallback strategy that installed its executable" {
  write_failing_uv
  write_installing_python

  run_mem0_install

  [ "$status" -eq 0 ]
  [[ "$output" == *"Mem0 installation strategy: python3 -m pip --user"* ]]
  [[ "$output" == *"✓ Mem0 MCP installed"* ]]
}
