#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  mkdir -p "$NF_NOVELS_DIR"
}

teardown() {
  nf_sandbox_teardown
}

generate_config() {
  local graphiti_selected="$1"
  local graphiti_install="$2"
  local graphiti_credential="$3"
  local graphiti_verification="$4"
  local workshop_selected="${5:-false}"
  local workshop_install="${6:-declined}"
  local workshop_verification="${7:-skipped}"

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_TEST_SETUP="$NF_SETUP" \
    TEST_GRAPHITI_SELECTED="$graphiti_selected" TEST_GRAPHITI_INSTALL="$graphiti_install" \
    TEST_GRAPHITI_CREDENTIAL="$graphiti_credential" TEST_GRAPHITI_VERIFICATION="$graphiti_verification" \
    TEST_WORKSHOP_SELECTED="$workshop_selected" TEST_WORKSHOP_INSTALL="$workshop_install" \
    TEST_WORKSHOP_VERIFICATION="$workshop_verification" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      NF_WITH_GRAPHITI="$TEST_GRAPHITI_SELECTED"
      NF_GRAPHITI_INSTALL_STATE="$TEST_GRAPHITI_INSTALL"
      NF_GRAPHITI_CREDENTIAL_STATE="$TEST_GRAPHITI_CREDENTIAL"
      NF_GRAPHITI_VERIFICATION_STATE="$TEST_GRAPHITI_VERIFICATION"
      NF_WITH_WRITERS_WORKSHOP="$TEST_WORKSHOP_SELECTED"
      NF_WRITERS_WORKSHOP_INSTALL_STATE="$TEST_WORKSHOP_INSTALL"
      NF_WRITERS_WORKSHOP_VERIFICATION_STATE="$TEST_WORKSHOP_VERIFICATION"
      install_opencode_json
    '
}

@test "declined MCP components are omitted from generated configuration" {
  generate_config false declined missing skipped

  [ "$status" -eq 0 ]
  [ "$(jq '.mcp | length' "${NF_NOVELS_DIR}/opencode.json")" -eq 0 ]
}

@test "an accepted but uncredentialed component remains disabled with a reason" {
  generate_config true installed missing verified

  [ "$status" -eq 0 ]
  [ "$(jq -r '.mcp["graphiti-memory"].enabled' "${NF_NOVELS_DIR}/opencode.json")" = false ]
  [ "$(jq -r '.mcp["graphiti-memory"].environment.NOVEL_FORGE_DISABLED_REASON' \
    "${NF_NOVELS_DIR}/opencode.json")" = "required credential OPENAI_API_KEY is absent" ]
}

@test "an accepted component that failed verification remains present disabled with a reason" {
  generate_config true installed present failed

  [ "$status" -eq 0 ]
  [ "$(jq -r '.mcp["graphiti-memory"].enabled' "${NF_NOVELS_DIR}/opencode.json")" = false ]
  [ "$(jq -r '.mcp["graphiti-memory"].environment.NOVEL_FORGE_DISABLED_REASON' \
    "${NF_NOVELS_DIR}/opencode.json")" = "health verification failed" ]
}

@test "only installed credentialed and verified components are enabled" {
  generate_config true installed present verified true installed verified

  [ "$status" -eq 0 ]
  [ "$(jq -r '.mcp["graphiti-memory"].enabled' "${NF_NOVELS_DIR}/opencode.json")" = true ]
  [ "$(jq -r '.mcp["ai-writers-workshop"].enabled' "${NF_NOVELS_DIR}/opencode.json")" = true ]
  [ "$(jq -r '.mcp["graphiti-memory"].environment.NOVEL_FORGE_DISABLED_REASON // empty' \
    "${NF_NOVELS_DIR}/opencode.json")" = "" ]
}
