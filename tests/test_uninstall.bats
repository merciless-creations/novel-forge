#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_require_os_account_support
  nf_sandbox_setup
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  mkdir -p "${NF_NOVELS_DIR}" "${HOME}/.local/bin" \
    "${HOME}/.local/share/mcp-servers/graphiti" \
    "${HOME}/.local/share/mcp-servers/ai_writers_workshop" \
    "${NF_CONFIG_DIR}"
  printf 'author manuscript\n' > "${NF_NOVELS_DIR}/chapter.md"
  printf 'secret=value\n' > "${NF_CONFIG_DIR}/env"
  printf '%s\n' watcher > "${HOME}/.local/bin/novel-forge-watcher"
  printf '%s\n' author > "${HOME}/.local/bin/novel-forge"
  printf '%s\n' validator > "${HOME}/.local/bin/novel-forge-validator"
  printf '%s\n' graphiti-token > \
    "${HOME}/.local/share/mcp-servers/graphiti/.novel-forge-owner"
  printf '%s\n' workshop-token > \
    "${HOME}/.local/share/mcp-servers/ai_writers_workshop/.novel-forge-owner"
  printf 'framework_version=0.9.0\nnovels_dir=%s\nowned_graphiti_dir=%s\nowned_graphiti_token=graphiti-token\nowned_writers_workshop_dir=%s\nowned_writers_workshop_token=workshop-token\nowned_watcher_launcher_sha256=%s\nowned_author_launcher_sha256=%s\nowned_validator_sha256=%s\n' \
    "$NF_NOVELS_DIR" \
    "${HOME}/.local/share/mcp-servers/graphiti" \
    "${HOME}/.local/share/mcp-servers/ai_writers_workshop" \
    "$(nf_sha256 "${HOME}/.local/bin/novel-forge-watcher")" \
    "$(nf_sha256 "${HOME}/.local/bin/novel-forge")" \
    "$(nf_sha256 "${HOME}/.local/bin/novel-forge-validator")" > "$NF_INSTALL_MARKER"
}

teardown() {
  # A handful of tests below exercise the real service account against a
  # real throwaway account; they set these two before doing anything risky
  # so a failed assertion mid-test still leaves nothing real-account-shaped
  # behind, matching tests/test_service_account.bats's own convention.
  if [[ -n "${NF_TEST_SA_CLEANUP_NAME:-}" ]]; then
    nf_os_account_remove "$NF_TEST_SA_CLEANUP_NAME"
    nf_os_group_remove "$NF_TEST_SA_CLEANUP_NAME"
    nf_os_group_remove "${NF_TEST_SA_CLEANUP_NAME}-status"
    # /var/lib/... is Linux's NF_SERVICE_ACCOUNT_HOME shape; /var/... (no
    # "lib") is macOS's, per lib/service_account.sh's own platform branch.
    case "${NF_TEST_SA_CLEANUP_HOME:-}" in
      /var/lib/nf-test-uns-* | /var/nf-test-uns-*) sudo rm -rf -- "$NF_TEST_SA_CLEANUP_HOME" ;;
    esac
  fi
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
  [ ! -e "${HOME}/.local/bin/novel-forge" ]
  [ ! -e "${HOME}/.local/bin/novel-forge-validator" ]
  [ ! -e "${HOME}/.local/share/mcp-servers/graphiti" ]
  [ ! -e "${HOME}/.local/share/mcp-servers/ai_writers_workshop" ]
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
  [[ "$output" == *"install marker does not record an owned path"* ]]
}

@test "direct uninstall preserves a legacy workshop checkout with a mismatched ownership token" {
  printf '%s\n' author-token > \
    "${HOME}/.local/share/mcp-servers/ai_writers_workshop/.novel-forge-owner"

  run_uninstall false yes

  [ "$status" -eq 0 ]
  [ -f "${HOME}/.local/share/mcp-servers/ai_writers_workshop/.novel-forge-owner" ]
  [[ "$output" == *"ownership token does not match the install record"* ]]
  [ -f "${NF_NOVELS_DIR}/chapter.md" ]
}

@test "uninstall preserves a managed path that was deleted and recreated without its ownership marker" {
  rm -rf "${HOME}/.local/share/mcp-servers/graphiti"
  mkdir -p "${HOME}/.local/share/mcp-servers/graphiti"
  printf '%s\n' 'author replacement' > \
    "${HOME}/.local/share/mcp-servers/graphiti/notes.txt"

  run_uninstall false yes

  [ "$status" -eq 0 ]
  [ -f "${HOME}/.local/share/mcp-servers/graphiti/notes.txt" ]
}

@test "uninstall preserves a launcher whose contents no longer match the install record" {
  printf '%s\n' '#!/bin/sh' 'exit 0' > "${HOME}/.local/bin/novel-forge"

  run_uninstall false yes

  [ "$status" -eq 0 ]
  [ -f "${HOME}/.local/bin/novel-forge" ]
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
  [ -e "${HOME}/.local/bin/novel-forge" ]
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
      marker_get pin_falkordb
      marker_get pin_uv
      marker_get pin_docker_installer
      marker_get pin_validator
    '

  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 5 ]
  [[ "${lines[0]}" == mcp-* ]]
  [ "${lines[4]}" = "$(awk -F= '$1 == "NF_VALIDATOR_VERSION" { print $2 }' "${NF_REPO_ROOT}/pins.env")" ]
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
      nf_service_account_provision() { :; }
      install_docker_falkordb() { :; }
      install_uv() { :; }
      install_mcp_servers() { :; }
      configure_api_keys() { :; }
      check_validator_install() { :; }
      nf_repository_framework_needs_repair() { return 1; }
      nf_watcher_install_needs_repair() { return 1; }
      setup_novels_repo() { return 91; }
      install_watcher() { return 92; }
      nf_capture_fresh_install_metadata_baseline() { :; }
      nf_service_account_apply_acls() { :; }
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
    nf_verify_review() { return 2; }
    run_install_verification
  '

  [ "$status" -ne 0 ]
  [[ "$output" == *"managed-services=failed"* ]]
  [[ "$output" == *"graphiti-memory=skipped"* ]]
  [[ "$output" == *"editorial-review=unverified"* ]]
}

# ─── enforce-canon-os-boundary Task Group 12 ───────────────────────────────

@test "uninstall stops services before restoring metadata, and restores metadata before removing the service account" {
  local log="${NF_TEST_TMP}/uninstall-order.log"
  : > "$log"

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" NF_TEST_LOG="$log" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      NF_SERVICE_MANAGER=none
      prompt_yes_no() { return 0; }
      uninstall_services() { printf "services\n" >> "$NF_TEST_LOG"; }
      uninstall_restore_protected_metadata() { printf "metadata\n" >> "$NF_TEST_LOG"; }
      uninstall_service_account() { printf "account\n" >> "$NF_TEST_LOG"; }
      uninstall_falkordb() { :; }
      uninstall_owned_file() { :; }
      uninstall_owned_directory() { :; }
      uninstall_novels_repository() { :; }
      uninstall_framework
    '

  [ "$status" -eq 0 ]
  [ "$(< "$log")" = "$(printf 'services\nmetadata\naccount')" ]
}

@test "uninstall restores recorded ownership and ACL exactly, removes the account it created, and preserves content" {
  # macOS gives each login its own private /var/folders/.../T/ tmp chain
  # that a throwaway account cannot traverse by default; the sandbox root
  # itself being traversable is not enough when its ancestors are not.
  nf_test_open_ancestors "$NF_TEST_TMP"
  chmod 711 "$NF_TEST_TMP"
  local test_id="nf-test-uns-$$"
  export NF_TEST_SA_CLEANUP_NAME="$test_id"
  export NF_SERVICE_ACCOUNT_NAME="$test_id"
  export NF_SERVICE_ACCOUNT_GROUP="$test_id"
  export NF_SERVICE_STATUS_GROUP="${test_id}-status"
  unset NF_SERVICE_ACCOUNT_HOME
  export NF_OPENCODE="${HOME}/.opencode/bin/opencode"
  mkdir -p "$(dirname "$NF_OPENCODE")"
  printf '#!/bin/sh\n' > "$NF_OPENCODE"
  chmod +x "$NF_OPENCODE"
  export NF_HEALTH_STATUS_DIR="${NF_TEST_TMP}/health-status"

  local series="${NF_NOVELS_DIR}/series-a"
  mkdir -p "${series}/canon"
  printf '# Characters\n' > "${series}/canon/characters.md"
  chmod 640 "${series}/canon/characters.md"
  printf 'name: Series A\n' > "${series}/SERIES.yaml"
  local content_before acl_before
  content_before="$(nf_sha256 "${series}/canon/characters.md")"
  acl_before="$(nf_acl_text "${series}/canon/characters.md")"

  set --
  source "${NF_REPO_ROOT}/setup.sh" > /dev/null
  export NF_SERVICE_ACCOUNT_HOME
  export NF_TEST_SA_CLEANUP_HOME="$NF_SERVICE_ACCOUNT_HOME"
  nf_migrate_opencode_service_to_system_account() { :; }

  migrate_0_11_0_enforce_canon_os_boundary
  sudo -n -u "$test_id" cat "${series}/canon/characters.md" > /dev/null

  NF_SERVICE_MANAGER=none
  NF_REMOVE_NOVELS=false
  prompt_yes_no() { return 0; }
  uninstall_framework

  ! nf_sa_account_exists "$test_id"
  ! nf_sa_group_exists "$test_id"
  ! nf_sa_group_exists "${test_id}-status"
  [ ! -e "$NF_SERVICE_ACCOUNT_HOME" ]

  [ "$(nf_acl_text "${series}/canon/characters.md")" = "$acl_before" ]
  [ "$(nf_file_mode "${series}/canon/characters.md")" = "640" ]
  [ "$(nf_sha256 "${series}/canon/characters.md")" = "$content_before" ]
}

@test "uninstall preserves a service account it cannot prove it created" {
  # macOS gives each login its own private /var/folders/.../T/ tmp chain
  # that a throwaway account cannot traverse by default; the sandbox root
  # itself being traversable is not enough when its ancestors are not.
  nf_test_open_ancestors "$NF_TEST_TMP"
  chmod 711 "$NF_TEST_TMP"
  local test_id="nf-test-uns-$$"
  export NF_TEST_SA_CLEANUP_NAME="$test_id"
  export NF_SERVICE_ACCOUNT_NAME="$test_id"
  export NF_SERVICE_ACCOUNT_GROUP="$test_id"
  export NF_SERVICE_STATUS_GROUP="${test_id}-status"
  unset NF_SERVICE_ACCOUNT_HOME

  set --
  source "${NF_REPO_ROOT}/setup.sh" > /dev/null
  export NF_SERVICE_ACCOUNT_HOME
  export NF_TEST_SA_CLEANUP_HOME="$NF_SERVICE_ACCOUNT_HOME"

  # An account present under the expected name but that Novel Forge did not
  # create: no install-marker record, no ownership token — the identical
  # fixture tests/test_service_account.bats's own "an account ... Novel
  # Forge did not create is left completely unmodified" test uses.
  nf_os_account_create_foreign "$NF_SERVICE_ACCOUNT_NAME" "$NF_SERVICE_ACCOUNT_GROUP" "someone else's account"

  NF_SERVICE_MANAGER=none
  NF_REMOVE_NOVELS=false
  prompt_yes_no() { return 0; }
  run uninstall_framework

  [ "$status" -eq 0 ]
  [[ "$output" == *"Preserved service account ${test_id} because Novel Forge cannot prove it created it."* ]]
  nf_sa_account_exists "$test_id"
}

@test "uninstall preserves the state directory independently of the account, when only the directory's own marker fails" {
  # macOS gives each login its own private /var/folders/.../T/ tmp chain
  # that a throwaway account cannot traverse by default; the sandbox root
  # itself being traversable is not enough when its ancestors are not.
  nf_test_open_ancestors "$NF_TEST_TMP"
  chmod 711 "$NF_TEST_TMP"
  local test_id="nf-test-uns-$$"
  export NF_TEST_SA_CLEANUP_NAME="$test_id"
  export NF_SERVICE_ACCOUNT_NAME="$test_id"
  export NF_SERVICE_ACCOUNT_GROUP="$test_id"
  export NF_SERVICE_STATUS_GROUP="${test_id}-status"
  unset NF_SERVICE_ACCOUNT_HOME
  export NF_OPENCODE="${HOME}/.opencode/bin/opencode"
  mkdir -p "$(dirname "$NF_OPENCODE")"
  printf '#!/bin/sh\n' > "$NF_OPENCODE"
  chmod +x "$NF_OPENCODE"
  export NF_HEALTH_STATUS_DIR="${NF_TEST_TMP}/health-status"

  set --
  source "${NF_REPO_ROOT}/setup.sh" > /dev/null
  export NF_SERVICE_ACCOUNT_HOME
  export NF_TEST_SA_CLEANUP_HOME="$NF_SERVICE_ACCOUNT_HOME"
  nf_migrate_opencode_service_to_system_account() { :; }

  migrate_0_11_0_enforce_canon_os_boundary

  # The account itself still verifies; only its state directory's on-disk
  # marker is corrupted, simulating the directory having been recreated
  # by something other than Novel Forge after the real one was removed.
  nf_sa_priv_write_file "${NF_SERVICE_ACCOUNT_HOME}/.novel-forge-owner" "not-the-recorded-token"

  NF_SERVICE_MANAGER=none
  NF_REMOVE_NOVELS=false
  prompt_yes_no() { return 0; }
  run uninstall_framework

  [ "$status" -eq 0 ]
  [[ "$output" == *"Preserved ${NF_SERVICE_ACCOUNT_HOME} because Novel Forge cannot prove it created it."* ]]
  [ -e "$NF_SERVICE_ACCOUNT_HOME" ]
  ! nf_sa_account_exists "$test_id"
}

@test "an uninstall interrupted mid-restoration preserves content and resumes to full restoration on rerun" {
  # macOS gives each login its own private /var/folders/.../T/ tmp chain
  # that a throwaway account cannot traverse by default; the sandbox root
  # itself being traversable is not enough when its ancestors are not.
  nf_test_open_ancestors "$NF_TEST_TMP"
  chmod 711 "$NF_TEST_TMP"
  local test_id="nf-test-uns-$$"
  export NF_TEST_SA_CLEANUP_NAME="$test_id"
  export NF_SERVICE_ACCOUNT_NAME="$test_id"
  export NF_SERVICE_ACCOUNT_GROUP="$test_id"
  export NF_SERVICE_STATUS_GROUP="${test_id}-status"
  unset NF_SERVICE_ACCOUNT_HOME
  export NF_OPENCODE="${HOME}/.opencode/bin/opencode"
  mkdir -p "$(dirname "$NF_OPENCODE")"
  printf '#!/bin/sh\n' > "$NF_OPENCODE"
  chmod +x "$NF_OPENCODE"
  export NF_HEALTH_STATUS_DIR="${NF_TEST_TMP}/health-status"

  local series_a="${NF_NOVELS_DIR}/series-a"
  local series_b="${NF_NOVELS_DIR}/series-b"
  mkdir -p "${series_a}/canon" "${series_b}/canon"
  printf '# A\n' > "${series_a}/canon/characters.md"
  printf '# B\n' > "${series_b}/canon/characters.md"
  printf 'name: A\n' > "${series_a}/SERIES.yaml"
  printf 'name: B\n' > "${series_b}/SERIES.yaml"
  # Same reasoning as test_acl_grants.bats's own restrictive-umask fixtures:
  # without this, the file's plain "other" permission bit (from this host's
  # ordinary umask) would already let any account read it, regardless of
  # the ACL grant or its removal — the assertion below needs the ACL to be
  # the only thing standing between the agent and this file, or it proves
  # nothing about restoration actually removing the grant.
  chmod 600 "${series_a}/canon/characters.md" "${series_b}/canon/characters.md"
  local a_before b_before
  a_before="$(nf_sha256 "${series_a}/canon/characters.md")"
  b_before="$(nf_sha256 "${series_b}/canon/characters.md")"

  set --
  source "${NF_REPO_ROOT}/setup.sh" > /dev/null
  export NF_SERVICE_ACCOUNT_HOME
  export NF_TEST_SA_CLEANUP_HOME="$NF_SERVICE_ACCOUNT_HOME"
  nf_migrate_opencode_service_to_system_account() { :; }

  migrate_0_11_0_enforce_canon_os_boundary
  sudo -n -u "$test_id" cat "${series_a}/canon/characters.md" > /dev/null
  sudo -n -u "$test_id" cat "${series_b}/canon/characters.md" > /dev/null

  # Simulates a crash partway through the restoration loop: series-b's
  # record fails to restore, series-a's restores normally. The original
  # implementation is kept under a second name so the override can still
  # delegate to it for every path except the one simulating the crash.
  local real_restore
  real_restore="$(declare -f nf_restore_path_from_baseline)"
  eval "nf_restore_path_from_baseline_real${real_restore#nf_restore_path_from_baseline}"
  nf_restore_path_from_baseline() {
    case "$NF_METADATA_READ_DECODED_PATH" in
      *series-b/canon/characters.md) return 1 ;;
    esac
    nf_restore_path_from_baseline_real
  }

  NF_SERVICE_MANAGER=none
  NF_REMOVE_NOVELS=false
  prompt_yes_no() { return 0; }
  run uninstall_restore_protected_metadata
  [ "$status" -ne 0 ]

  # The interruption restored what it could (series-a's grant is gone) and
  # left the simulated-crash path exactly as it was (series-b's grant is
  # still there), while touching no content either way. A bare
  # `sudo -n -u ... test -r` cannot tell a real denial from sudo itself
  # failing to run the check at all, so this uses the three-state probe and
  # treats "could not determine" (status 2) as a failure, not as a pass.
  local probe=0
  nf_acl_account_can "$test_id" r "${series_a}/canon/characters.md" || probe=$?
  [ "$probe" -eq 1 ] || {
    echo "expected a denial, got status ${probe}: ${NF_ACL_PROBE_DETAIL:-}" >&2
    false
  }
  sudo -n -u "$test_id" cat "${series_b}/canon/characters.md" > /dev/null
  [ "$(nf_sha256 "${series_a}/canon/characters.md")" = "$a_before" ]
  [ "$(nf_sha256 "${series_b}/canon/characters.md")" = "$b_before" ]

  # Resuming (simply re-running, since every step here is idempotent)
  # restores what the interruption skipped and finishes the rest of
  # uninstall without the account or the account's own state directory
  # ever being deleted out from under a resumed restoration pass.
  eval "$real_restore"
  run uninstall_framework
  [ "$status" -eq 0 ]
  ! nf_sa_account_exists "$test_id"
  [ "$(nf_sha256 "${series_a}/canon/characters.md")" = "$a_before" ]
  [ "$(nf_sha256 "${series_b}/canon/characters.md")" = "$b_before" ]
}
