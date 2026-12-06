#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_CHECK="${NF_REPO_ROOT}/tests/check-mcp-components.sh"
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
}

teardown() {
  nf_sandbox_teardown
}

@test "every currently provisioned component has a documented caller" {
  run bash "$NF_CHECK" inventory
  [ "$status" -eq 0 ]
}

@test "a provisioned component without a caller fails by component name" {
  run bash "$NF_CHECK" inventory \
    "${NF_REPO_ROOT}/tests/fixtures/mcp-components/caller-less.conf" \
    "${NF_REPO_ROOT}/tests/fixtures/mcp-components"

  [ "$status" -ne 0 ]
  [[ "$output" == *"invented-server"* ]]
}

@test "every documented scoped-store call supplies its series scope" {
  run bash "$NF_CHECK" scopes
  [ "$status" -eq 0 ]
}

@test "a documented scoped-store call without scope fails by file and line" {
  run bash "$NF_CHECK" scopes \
    "${NF_REPO_ROOT}/tests/fixtures/mcp-components" \
    "scope-less.md"

  [ "$status" -ne 0 ]
  [[ "$output" == *"scope-less.md:1"* ]]
}

@test "a non-interactive install declines every optional component by default" {
  run env HOME="$HOME" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    resolve_optional_components > /dev/null
    printf "%s %s\n" "$NF_WITH_GRAPHITI" "$NF_WITH_WRITERS_WORKSHOP"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "false false" ]
}

@test "non-interactive flags deliberately select both optional components" {
  run env HOME="$HOME" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set -- --with-graphiti --with-ai-writers-workshop
    source "$NF_TEST_SETUP" > /dev/null
    resolve_optional_components > /dev/null
    printf "%s %s\n" "$NF_WITH_GRAPHITI" "$NF_WITH_WRITERS_WORKSHOP"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "true true" ]
}

@test "repair keeps already-installed optional components without prompting" {
  mkdir -p "${HOME}/.local/share/mcp-servers/graphiti"
  mkdir -p "${HOME}/.local/share/mcp-servers/ai_writers_workshop"

  run env HOME="$HOME" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    resolve_optional_components > /dev/null
    printf "%s %s\n" "$NF_WITH_GRAPHITI" "$NF_WITH_WRITERS_WORKSHOP"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "true true" ]
}

@test "the fresh-install core path runs when every optional component is declined" {
  local log="${NF_TEST_TMP}/steps"

  run env HOME="$HOME" NF_TEST_SETUP="$NF_SETUP" NF_STEP_LOG="$log" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    preflight() { :; }
    resolve_optional_components() {
      NF_WITH_GRAPHITI=false
      NF_WITH_WRITERS_WORKSHOP=false
    }
    install_system_deps() { printf "system\n" >> "$NF_STEP_LOG"; }
    install_validator() { printf "validator\n" >> "$NF_STEP_LOG"; }
    install_docker_falkordb() { printf "docker\n" >> "$NF_STEP_LOG"; }
    install_uv() { printf "uv\n" >> "$NF_STEP_LOG"; }
    install_mcp_servers() { printf "mcp\n" >> "$NF_STEP_LOG"; }
    configure_api_keys() { printf "keys\n" >> "$NF_STEP_LOG"; }
    setup_novels_repo() { printf "repo\n" >> "$NF_STEP_LOG"; }
    install_watcher() { printf "watcher\n" >> "$NF_STEP_LOG"; }
    install_services() { printf "services\n" >> "$NF_STEP_LOG"; }
    run_install_verification() { printf "verification\n" >> "$NF_STEP_LOG"; }
    nf_cleanup_shell_secrets() { printf "cleanup\n" >> "$NF_STEP_LOG"; }
    record_install_metadata() { printf "metadata\n" >> "$NF_STEP_LOG"; }
    finish() { printf "finish\n" >> "$NF_STEP_LOG"; }
    fresh_install
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$log")" = $'system\nvalidator\nmcp\nkeys\nrepo\nwatcher\nservices\nverification\ncleanup\nmetadata\nfinish' ]
}

@test "the 0.5.0 migration removes every Mem0 install artifact" {
  nf_load_upgrade_libs
  mkdir -p "${HOME}/.local/bin" "${HOME}/.config/novel-forge" "$NF_NOVELS_DIR"
  touch "${HOME}/.local/bin/mem0-mcp-server"
  printf 'export MEM0_API_KEY=secret\nexport KEEP=yes\n' > "$NF_SHELL_CONFIG"
  printf 'MEM0_API_KEY=secret\nHOME=%s\n' "$HOME" > "${HOME}/.config/novel-forge/env"
  printf '{"mcp":{"mem0":{"enabled":true},"author-server":{"enabled":true}}}\n' > "${NF_NOVELS_DIR}/opencode.json"

  run migrate_0_5_0_remove_mem0

  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing in Novel Forge called it"* ]]
  [ ! -e "${HOME}/.local/bin/mem0-mcp-server" ]
  ! grep -q MEM0_API_KEY "$NF_SHELL_CONFIG"
  ! grep -q MEM0_API_KEY "${HOME}/.config/novel-forge/env"
  [ "$(jq -r '.mcp | has("mem0")' "${NF_NOVELS_DIR}/opencode.json")" = false ]
  [ "$(jq -r '.mcp | has("author-server")' "${NF_NOVELS_DIR}/opencode.json")" = true ]
}
