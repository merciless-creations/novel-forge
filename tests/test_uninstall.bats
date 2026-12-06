#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  mkdir -p "${NF_NOVELS_DIR}" "${HOME}/.local/bin" \
    "${HOME}/.local/share/mcp-servers/graphiti" \
    "${HOME}/.local/share/mcp-servers/ai_writers_workshop" \
    "${NF_CONFIG_DIR}"
  printf 'author manuscript\n' > "${NF_NOVELS_DIR}/chapter.md"
  printf 'secret=value\n' > "${NF_CONFIG_DIR}/env"
  printf 'framework_version=0.7.0\nnovels_dir=%s\nowned_graphiti_dir=%s\nowned_writers_workshop_dir=%s\n' \
    "$NF_NOVELS_DIR" \
    "${HOME}/.local/share/mcp-servers/graphiti" \
    "${HOME}/.local/share/mcp-servers/ai_writers_workshop" > "$NF_INSTALL_MARKER"
  touch "${HOME}/.local/bin/novel-forge-watcher" \
    "${HOME}/.local/bin/novel-forge-validator"
}

teardown() {
  nf_sandbox_teardown
}

run_uninstall() {
  local remove_novels="$1"
  local confirm="$2"

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" TEST_REMOVE_NOVELS="$remove_novels" TEST_CONFIRM="$confirm" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      NF_SERVICE_MANAGER=none
      NF_REMOVE_NOVELS="$TEST_REMOVE_NOVELS"
      prompt_yes_no() { [[ "$TEST_CONFIRM" == yes ]]; }
      uninstall_framework
    '
}

@test "default uninstall removes framework tooling but preserves novels and secrets" {
  run_uninstall false yes

  [ "$status" -eq 0 ]
  [ -f "${NF_NOVELS_DIR}/chapter.md" ]
  [ -f "${NF_CONFIG_DIR}/env" ]
  [ ! -e "$NF_INSTALL_MARKER" ]
  [ ! -e "${HOME}/.local/bin/novel-forge-watcher" ]
  [ ! -e "${HOME}/.local/bin/novel-forge-validator" ]
  [ ! -e "${HOME}/.local/share/mcp-servers/graphiti" ]
  [[ "$output" == *"Preserved: ${NF_NOVELS_DIR}"* ]]
}

@test "explicit novels removal deletes author content only after confirmation" {
  run_uninstall true yes

  [ "$status" -eq 0 ]
  [ ! -e "$NF_NOVELS_DIR" ]
  [ -f "${NF_CONFIG_DIR}/env" ]
  [[ "$output" == *"explicitly requested, including all author content"* ]]
}

@test "uninstall preserves MCP directories without recorded ownership" {
  printf 'framework_version=0.7.0\nnovels_dir=%s\n' "$NF_NOVELS_DIR" > "$NF_INSTALL_MARKER"

  run_uninstall false yes

  [ "$status" -eq 0 ]
  [ -d "${HOME}/.local/share/mcp-servers/graphiti" ]
  [ -d "${HOME}/.local/share/mcp-servers/ai_writers_workshop" ]
}

@test "remove novels preserves a path that is not the recorded repository" {
  printf 'framework_version=0.7.0\nnovels_dir=%s/recorded-novels\n' "$HOME" > "$NF_INSTALL_MARKER"

  run_uninstall true yes

  [ "$status" -eq 0 ]
  [ -f "${NF_NOVELS_DIR}/chapter.md" ]
}

@test "declining the disclosed removal leaves every target unchanged" {
  run_uninstall false no

  [ "$status" -eq 0 ]
  [ -f "${NF_NOVELS_DIR}/chapter.md" ]
  [ -e "$NF_INSTALL_MARKER" ]
  [ -e "${HOME}/.local/bin/novel-forge-watcher" ]
  [[ "$output" == *"Uninstall cancelled. Nothing was removed."* ]]
}

@test "uninstall succeeds for a partially installed system" {
  rm -rf "${HOME}/.local/share/mcp-servers" "${HOME}/.local/bin"
  rm -f "$NF_INSTALL_MARKER"

  run_uninstall false yes

  [ "$status" -eq 0 ]
  [ -f "${NF_NOVELS_DIR}/chapter.md" ]
}

@test "successful install metadata records every resolved dependency pin" {
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_deploy_summary() { :; }
      record_install_metadata
      marker_get pin_graphiti
      marker_get pin_writers_workshop
      marker_get pin_falkordb
      marker_get pin_uv
      marker_get pin_docker_installer
      marker_get pin_validator
    '

  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 6 ]
  [[ "${lines[0]}" == mcp-* ]]
  [ "${lines[5]}" = 0.7.0 ]
}

@test "repair skips healthy repository and watcher deployment targets" {
  mkdir -p "${NF_NOVELS_DIR}/.opencode/skills" "${NF_NOVELS_DIR}/.novel-forge"
  touch "${NF_NOVELS_DIR}/AGENTS.md" "${NF_NOVELS_DIR}/opencode.json" \
    "${NF_NOVELS_DIR}/.novel-forge/watcher.sh"
  chmod +x "${HOME}/.local/bin/novel-forge-watcher" "${HOME}/.local/bin/novel-forge-validator"

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      run_preflight_checks() { :; }
      resolve_optional_components() { :; }
      install_system_deps() { :; }
      install_mcp_servers() { :; }
      configure_api_keys() { :; }
      check_validator_install() { :; }
      nf_repository_framework_needs_repair() { return 1; }
      nf_watcher_install_needs_repair() { return 1; }
      setup_novels_repo() { return 91; }
      install_watcher() { return 92; }
      install_services() { :; }
      run_install_verification() { :; }
      install_opencode_json() { :; }
      nf_cleanup_shell_secrets() { :; }
      nf_deploy_summary() { :; }
      run_repair
    '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Repair complete"* ]]
}

@test "verification summary distinguishes skipped unverified and failed and exits nonzero" {
  run env HOME="$HOME" NF_TEST_VERIFICATION="${NF_REPO_ROOT}/lib/verification.sh" bash -c '
    source "$NF_TEST_VERIFICATION"
    log_info() { echo "$*"; }
    nf_verify_managed_services() { return 1; }
    nf_verify_graphiti() { NF_GRAPHITI_VERIFICATION_STATE=skipped; return 0; }
    nf_verify_writers_workshop() { NF_WRITERS_WORKSHOP_VERIFICATION_STATE=verified; return 0; }
    nf_verify_review() { return 2; }
    run_install_verification
  '

  [ "$status" -ne 0 ]
  [[ "$output" == *"managed-services=failed"* ]]
  [[ "$output" == *"graphiti-memory=skipped"* ]]
  [[ "$output" == *"ai-writers-workshop=verified"* ]]
  [[ "$output" == *"editorial-review=unverified"* ]]
}
