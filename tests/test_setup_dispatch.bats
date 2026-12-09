#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  nf_load_version_lib
}

# enforce-canon-os-boundary: `setup.sh --upgrade` now provisions a real
# service account and grants real ACLs through the 0.11.0 migration (Task
# 11.1). The dispatch tests below exercise upgrade bookkeeping unrelated to
# that boundary (version marker, skill deployment, idempotency) and must
# never attempt a real useradd/setfacl/systemctl against the host actually
# running this suite, so this helper sources setup.sh and stubs the three
# OS-mutating entry points exactly like tests/fixtures/install-e2e/
# harness.bash already stubs them for the fresh-install path, then invokes
# main() the same way a bare `bash setup.sh "$@"` would. Everything else —
# migrations, deployment, marker bookkeeping — runs for real.
run_setup_cli() {
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" bash -c '
      set -- "$@"
      source "$NF_TEST_SETUP" > /dev/null
      install_system_deps() { :; }
      install_validator() { :; }
      nf_service_account_ensure() { NF_SERVICE_ACCOUNT_RESULT=hardened; }
      nf_service_account_apply_acls() { :; }
      nf_migrate_opencode_service_to_system_account() { :; }
      main
    ' _ "$@"
}

teardown() {
  nf_sandbox_teardown
}

guard() {
  run bash -c '
    setup="$1"; dir="$2"
    set --
    source "$setup" > /dev/null 2>&1
    is_removable_installer_dir "$dir"
  ' _ "${NF_SETUP}" "$1"
}

make_installer_dir() {
  local dir="$1"
  mkdir -p "${dir}/lib" "${dir}/templates"
  touch "${dir}/setup.sh" "${dir}/lib/platform.sh"
}

@test "status reports no installation when nothing is present" {
  run bash "${NF_SETUP}" --status
  [ "$status" -eq 0 ]
  [[ "$output" == *"no existing installation"* ]]
}

@test "status changes nothing" {
  nf_fake_legacy_install
  run bash "${NF_SETUP}" --status
  [ "$status" -eq 0 ]
  [ ! -e "${NF_INSTALL_MARKER}" ]
}

@test "status recognises an installation predating version markers" {
  nf_fake_legacy_install
  run bash "${NF_SETUP}" --status
  [ "$status" -eq 0 ]
  [[ "$output" == *"before version markers existed"* ]]
}

@test "status lists the missing components of an incomplete installation" {
  nf_fake_partial_install
  run bash "${NF_SETUP}" --status
  [ "$status" -eq 0 ]
  [[ "$output" == *"incomplete installation"* ]]
  [[ "$output" == *"missing: ${HOME}/.local/bin/novel-forge-watcher"* ]]
}

@test "status reports an older marked installation as upgradable" {
  mkdir -p "${NF_CONFIG_DIR}"
  printf 'framework_version=0.1.5\n' > "${NF_INSTALL_MARKER}"
  run bash "${NF_SETUP}" --status
  [ "$status" -eq 0 ]
  [[ "$output" == *"at version 0.1.5"* ]]
}

@test "upgrade summary reports backups made by multiple migrations" {
  local payload="${NF_TEST_TMP}/migration-payload"
  local first_backup second_backup
  mkdir -p "$payload" "$NF_CONFIG_DIR"
  printf '%s\n' 'new first payload' > "${payload}/first"
  printf '%s\n' 'new second payload' > "${payload}/second"

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" \
    NF_INSTALL_MARKER="$NF_INSTALL_MARKER" NF_TEST_SETUP="$NF_SETUP" \
    NF_TEST_PAYLOAD="$payload" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      mkdir -p "$NF_NOVELS_DIR" "$(dirname "$NF_INSTALL_MARKER")"
      printf "%s\n" "old first payload" > "$NF_NOVELS_DIR/AGENTS.md"
      printf "%s\n" "old second payload" > "$NF_NOVELS_DIR/AI Prompt.md"
      nf_manifest_record "$NF_NOVELS_DIR" AGENTS.md \
        "$(nf_sha256 "$NF_NOVELS_DIR/AGENTS.md")"
      nf_manifest_record "$NF_NOVELS_DIR" "AI Prompt.md" \
        "$(nf_sha256 "$NF_NOVELS_DIR/AI Prompt.md")"
      printf "%s\n" "author first edit" >> "$NF_NOVELS_DIR/AGENTS.md"
      printf "%s\n" "author second edit" >> "$NF_NOVELS_DIR/AI Prompt.md"
      printf "%s\n" "framework_version=0.1.0" > "$NF_INSTALL_MARKER"

      migrate_first_backup() {
        nf_deploy_reset
        nf_deploy_file "$NF_TEST_PAYLOAD/first" "$NF_NOVELS_DIR" AGENTS.md
      }
      migrate_second_backup() {
        nf_deploy_reset
        nf_deploy_file "$NF_TEST_PAYLOAD/second" "$NF_NOVELS_DIR" "AI Prompt.md"
      }
      restore_optional_component_selection() { :; }
      install_system_deps() { :; }
      install_validator() { :; }
      nf_migrate_launchd_secret_loading() { :; }
      nf_import_shell_secrets() { :; }
      nf_cleanup_shell_secrets() { :; }

      NF_FRAMEWORK_VERSION=0.3.0
      NF_MIGRATIONS=(
        "0.2.0:migrate_first_backup"
        "0.3.0:migrate_second_backup"
      )
      run_upgrade outdated
    '

  [ "$status" -eq 0 ]
  first_backup="$(find "${NF_NOVELS_DIR}/.novel-forge/backups" -type f -name 'AGENTS.md.*.bak' -print -quit)"
  second_backup="$(find "${NF_NOVELS_DIR}/.novel-forge/backups" -type f -name 'AI Prompt.md.*.bak' -print -quit)"
  [[ -n "$first_backup" && -n "$second_backup" ]]
  [[ "$output" == *"${first_backup}"* ]]
  [[ "$output" == *"${second_backup}"* ]]
}

@test "status reports a marker from a newer installer" {
  mkdir -p "${NF_CONFIG_DIR}"
  printf 'framework_version=99.0.0\n' > "${NF_INSTALL_MARKER}"
  run bash "${NF_SETUP}" --status
  [ "$status" -eq 0 ]
  [[ "$output" == *"newer than this installer"* ]]
}

@test "status fails without mutating when the marker cannot be classified" {
  mkdir -p "${NF_CONFIG_DIR}"
  printf 'installed_at=yesterday\n' > "${NF_INSTALL_MARKER}"
  run bash "${NF_SETUP}" --status
  [ "$status" -ne 0 ]
  run cat "${NF_INSTALL_MARKER}"
  [ "$output" = "installed_at=yesterday" ]
}

@test "upgrade migrates an installation predating version markers" {
  nf_fake_legacy_install
  run_setup_cli --upgrade
  [ "$status" -eq 0 ]
  run grep -c "^framework_version=${NF_FRAMEWORK_VERSION}\$" "${NF_INSTALL_MARKER}"
  [ "$output" = "1" ]
}

@test "upgrade records the novels directory it migrated" {
  nf_fake_legacy_install
  run_setup_cli --upgrade
  [ "$status" -eq 0 ]
  run grep '^novels_dir=' "${NF_INSTALL_MARKER}"
  [ "$output" = "novels_dir=${NF_NOVELS_DIR}" ]
}

@test "upgrade is idempotent" {
  nf_fake_legacy_install
  run_setup_cli --upgrade
  [ "$status" -eq 0 ]
  run_setup_cli --upgrade
  [ "$status" -eq 0 ]
  run grep -c '^framework_version=' "${NF_INSTALL_MARKER}"
  [ "$output" = "1" ]
}

@test "upgrade reports how many steps it applied" {
  nf_fake_legacy_install
  run_setup_cli --upgrade
  [ "$status" -eq 0 ]
  [[ "$output" =~ \(([0-9]+)\ step\(s\)\ applied\) ]]
  [ "${BASH_REMATCH[1]}" -gt 0 ]
}

@test "upgrade does not claim to have upgraded when nothing was pending" {
  nf_fake_legacy_install
  run_setup_cli --upgrade
  [ "$status" -eq 0 ]
  run_setup_cli --upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *"No upgrade steps were needed"* ]]
  [[ "$output" != *"step(s) applied"* ]]
}

@test "upgrade timestamps only the run that applied steps" {
  nf_fake_legacy_install
  run_setup_cli --upgrade
  [ "$status" -eq 0 ]
  run grep '^upgraded_at=' "${NF_INSTALL_MARKER}"
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^upgraded_at=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]

  local before
  before="$(cat "${NF_INSTALL_MARKER}")"
  run_setup_cli --upgrade
  [ "$status" -eq 0 ]
  [ "$(cat "${NF_INSTALL_MARKER}")" = "$before" ]
}

@test "upgrade refuses to downgrade a newer installation" {
  mkdir -p "${NF_CONFIG_DIR}"
  printf 'framework_version=99.0.0\n' > "${NF_INSTALL_MARKER}"
  run_setup_cli --upgrade
  [ "$status" -ne 0 ]
  run grep '^framework_version=' "${NF_INSTALL_MARKER}"
  [ "$output" = "framework_version=99.0.0" ]
}

@test "upgrade refuses an installation that is not there" {
  run_setup_cli --upgrade
  [ "$status" -ne 0 ]
  [ ! -e "${NF_INSTALL_MARKER}" ]
}

@test "upgrade installs system dependencies before running migrations" {
  nf_fake_legacy_install

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" NF_DEPS_PROBE="${NF_TEST_TMP}/deps-ran" bash -c '
      set -- --upgrade
      source "$NF_TEST_SETUP" > /dev/null
      nf_service_account_ensure() { NF_SERVICE_ACCOUNT_RESULT=hardened; }
      nf_service_account_apply_acls() { :; }
      nf_migrate_opencode_service_to_system_account() { :; }
      install_system_deps() { : > "$NF_DEPS_PROBE"; }
      install_validator() { :; }
      main
    '

  [ "$status" -eq 0 ]
  [ -f "${NF_TEST_TMP}/deps-ran" ]
}

@test "upgrade carries the pinned validator to the installation" {
  nf_fake_legacy_install

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" NF_VALIDATOR_PROBE="${NF_TEST_TMP}/validator-refreshed" bash -c '
      set -- --upgrade
      source "$NF_TEST_SETUP" > /dev/null
      nf_service_account_ensure() { NF_SERVICE_ACCOUNT_RESULT=hardened; }
      nf_service_account_apply_acls() { :; }
      nf_migrate_opencode_service_to_system_account() { :; }
      install_system_deps() { :; }
      install_validator() { :; }
      install_validator() { : > "$NF_VALIDATOR_PROBE"; }
      main
    '

  [ "$status" -eq 0 ]
  [ -f "${NF_TEST_TMP}/validator-refreshed" ]
}

@test "upgrade refusing an absent installation never reaches the validator" {
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" NF_VALIDATOR_PROBE="${NF_TEST_TMP}/validator-refreshed" bash -c '
      set -- --upgrade
      source "$NF_TEST_SETUP" > /dev/null
      install_system_deps() { :; }
      install_validator() { :; }
      install_validator() { : > "$NF_VALIDATOR_PROBE"; }
      main
    '

  [ "$status" -ne 0 ]
  [ ! -e "${NF_TEST_TMP}/validator-refreshed" ]
}

@test "upgrade stops before migrating when system dependency installation fails" {
  nf_fake_legacy_install

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" bash -c '
      set -- --upgrade
      source "$NF_TEST_SETUP" > /dev/null
      nf_service_account_ensure() { NF_SERVICE_ACCOUNT_RESULT=hardened; }
      nf_service_account_apply_acls() { :; }
      nf_migrate_opencode_service_to_system_account() { :; }
      install_system_deps() { return 1; }
      main
    '

  [ "$status" -ne 0 ]
  [ ! -e "${NF_INSTALL_MARKER}" ]
}

@test "a recorded novels directory is used when none is given" {
  export NF_NOVELS_DIR="${HOME}/elsewhere"
  nf_fake_legacy_install
  run_setup_cli --novels-dir "${HOME}/elsewhere" --upgrade
  [ "$status" -eq 0 ]

  unset NF_NOVELS_DIR
  run bash "${NF_SETUP}" --status
  [ "$status" -eq 0 ]
  [[ "$output" == *"Novels directory: ${HOME}/elsewhere"* ]]
}

@test "an explicit novels directory overrides the recorded one" {
  mkdir -p "${NF_CONFIG_DIR}"
  printf 'framework_version=0.2.0\nnovels_dir=%s/recorded\n' "${HOME}" > "${NF_INSTALL_MARKER}"
  run bash "${NF_SETUP}" --novels-dir "${HOME}/explicit" --status
  [ "$status" -eq 0 ]
  [[ "$output" == *"Novels directory: ${HOME}/explicit"* ]]
}

@test "help lists the actions and exits cleanly" {
  run bash "${NF_SETUP}" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"--status"* ]]
  [[ "$output" == *"--upgrade"* ]]
  [[ "$output" == *"--repair"* ]]
}

@test "an unknown option is rejected" {
  run bash "${NF_SETUP}" --wat
  [ "$status" -ne 0 ]
}

@test "automatic same-version rerun invokes repair instead of returning early" {
  mkdir -p "$NF_CONFIG_DIR"
  printf 'framework_version=%s\n' "$NF_FRAMEWORK_VERSION" > "$NF_INSTALL_MARKER"

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" NF_REPAIR_PROBE="${NF_TEST_TMP}/repair-ran" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      run_repair() { : > "$NF_REPAIR_PROBE"; }
      cmd_auto
    '

  [ "$status" -eq 0 ]
  [ -f "${NF_TEST_TMP}/repair-ran" ]
}

@test "automatic same-version rerun propagates repair failure" {
  mkdir -p "$NF_CONFIG_DIR"
  printf 'framework_version=%s\n' "$NF_FRAMEWORK_VERSION" > "$NF_INSTALL_MARKER"

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      run_repair() { return 73; }
      cmd_auto
    '

  [ "$status" -eq 73 ]
}

@test "repair called as a condition still stops on an inner deployment failure" {
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" NF_SERVICE_PROBE="${NF_TEST_TMP}/services-ran" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      run_preflight_checks() { :; }
      resolve_optional_components() { :; }
      install_system_deps() { :; }
      install_validator() { :; }
      nf_service_account_provision() { :; }
      install_mcp_servers() { :; }
      configure_api_keys() { :; }
      check_validator_install() { :; }
      configure_git_identity() { :; }
      git() { return 0; }
      nf_deploy_file() { [[ "$3" == AGENTS.md ]] && return 66; return 0; }
      nf_deploy_skills() { printf "7\n"; }
      nf_region_boundary_enable_allowed() { :; }
      nf_create_series_staging() { :; }
      install_opencode_json() { :; }
      install_watcher() { :; }
      install_services() { : > "$NF_SERVICE_PROBE"; }
      run_install_verification() { :; }
      nf_cleanup_shell_secrets() { :; }
      record_install_metadata() { :; }
      if run_repair; then
        exit 0
      else
        exit $?
      fi
    '

  [ "$status" -ne 0 ]
  [ ! -e "${NF_TEST_TMP}/services-ran" ]
}

@test "repair detection rejects executable launchers whose recorded contents changed" {
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      mkdir -p "$NF_NOVELS_DIR"
      install_watcher > /dev/null
      printf "%s\n" "#!/bin/sh" "exit 0" > "$HOME/.local/bin/novel-forge-watcher"
      printf "%s\n" "#!/bin/sh" "exit 0" > "$HOME/.local/bin/novel-forge"
      chmod +x "$HOME/.local/bin/novel-forge-watcher" "$HOME/.local/bin/novel-forge"
      nf_watcher_install_needs_repair || exit 81
      install_watcher > /dev/null
      grep -q "exec bash .*\.novel-forge/novel-forge" "$HOME/.local/bin/novel-forge"
      grep -q "exec bash .*\.novel-forge/watcher.sh" "$HOME/.local/bin/novel-forge-watcher"
    '

  [ "$status" -eq 0 ]
}

@test "systemd setup called as a condition stops when daemon reload fails" {
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      NF_SERVICE_MANAGER=systemd
      NF_SERVICE_DIR="$HOME/.config/systemd/user"
      systemctl() {
        [[ "$*" == "--user daemon-reload" ]] && return 74
        return 0
      }
      if install_services; then
        exit 0
      else
        exit $?
      fi
    '

  [ "$status" -eq 1 ]
  [[ "$output" != *"Services enabled"* ]]
}

@test "metadata recording called as a condition stops at the first marker failure" {
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" NF_MARKER_LOG="${NF_TEST_TMP}/marker-log" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_deploy_summary() { :; }
      marker_exists() { return 1; }
      marker_record_install() { printf "framework_version\n" >> "$NF_MARKER_LOG"; }
      marker_set() {
        printf "%s\n" "$1" >> "$NF_MARKER_LOG"
        [[ "$1" != dropzone ]]
      }
      if record_install_metadata; then
        exit 0
      else
        exit $?
      fi
    '

  [ "$status" -eq 1 ]
  grep -q '^dropzone$' "${NF_TEST_TMP}/marker-log"
  ! grep -q '^pin_graphiti$' "${NF_TEST_TMP}/marker-log"
}

# ─── OpenCode serve-command detection (lib/platform.sh) ─────────────────────
# OpenCode 2.x dropped the `web` subcommand that every prior unit template
# hardcoded; the detector asks the real binary's own `--help` listing rather
# than branching on a version number.

nf_write_fake_opencode_help() {
  local path="$1"
  local body="$2"

  mkdir -p "$(dirname "$path")"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'cat <<'"'"'HELP'"'"'\n'
    printf '%s\n' "$body"
    printf 'HELP\n'
  } > "$path"
  chmod +x "$path"
}

@test "the serve-command detector prefers web when both web and serve exist" {
  nf_write_fake_opencode_help "${NF_TEST_TMP}/opencode" \
'Commands:
  opencode acp                 start ACP (Agent Client Protocol) server
  opencode run [message..]     run opencode with a message
  opencode serve               starts a headless opencode server
  opencode web                 start opencode server and open web interface'

  run bash -c '
    platform="$1"; bin="$2"
    set --
    source "$platform" > /dev/null
    nf_detect_opencode_serve_command "$bin"
    echo "$NF_OPENCODE_SERVE_COMMAND"
  ' _ "${NF_REPO_ROOT}/lib/platform.sh" "${NF_TEST_TMP}/opencode"

  [ "$status" -eq 0 ]
  [ "$output" = "web" ]
}

@test "the serve-command detector falls back to serve when web is absent" {
  nf_write_fake_opencode_help "${NF_TEST_TMP}/opencode" \
'Commands:
  opencode acp                 start ACP server
  opencode api                 manage the API
  opencode mcp                 manage MCP servers
  opencode service             manage background services
  opencode serve               Start the v2 API and web server'

  run bash -c '
    platform="$1"; bin="$2"
    set --
    source "$platform" > /dev/null
    nf_detect_opencode_serve_command "$bin"
    echo "$NF_OPENCODE_SERVE_COMMAND"
  ' _ "${NF_REPO_ROOT}/lib/platform.sh" "${NF_TEST_TMP}/opencode"

  [ "$status" -eq 0 ]
  [ "$output" = "serve" ]
}

@test "the serve-command detector hard-fails when neither web nor serve exists" {
  nf_write_fake_opencode_help "${NF_TEST_TMP}/opencode" \
'Commands:
  opencode acp                 start ACP server
  opencode mcp                 manage MCP servers'

  run bash -c '
    platform="$1"; bin="$2"
    set --
    source "$platform" > /dev/null
    nf_detect_opencode_serve_command "$bin"
  ' _ "${NF_REPO_ROOT}/lib/platform.sh" "${NF_TEST_TMP}/opencode"

  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "the serve-command detector reports a failure detail naming the cause" {
  nf_write_fake_opencode_help "${NF_TEST_TMP}/opencode" \
'Commands:
  opencode acp                 start ACP server'

  run bash -c '
    platform="$1"; bin="$2"
    set --
    source "$platform" > /dev/null
    nf_detect_opencode_serve_command "$bin"
    echo "$NF_OPENCODE_SERVE_COMMAND_FAIL_DETAIL"
  ' _ "${NF_REPO_ROOT}/lib/platform.sh" "${NF_TEST_TMP}/opencode"

  [[ "$output" == *"neither 'web' nor 'serve'"* ]]
}

@test "the serve-command detector reads the OpenCode 2.x subcommand listing" {
  nf_write_fake_opencode_help "${NF_TEST_TMP}/opencode" \
'DESCRIPTION
  OpenCode

USAGE
  $ opencode [project] [flags] [command]

SUBCOMMANDS
  upgrade, update    Upgrade OpenCode to the latest or a specific version
  acp                Start an Agent Client Protocol server
  api                Make a request to the running server
  serve              Start the v2 API and web server'

  run bash -c '
    platform="$1"; bin="$2"
    set --
    source "$platform" > /dev/null
    nf_detect_opencode_serve_command "$bin"
    echo "$NF_OPENCODE_SERVE_COMMAND"
  ' _ "${NF_REPO_ROOT}/lib/platform.sh" "${NF_TEST_TMP}/opencode"

  [ "$status" -eq 0 ]
  [ "$output" = "serve" ]
}

@test "the serve-command detector matches an alias listed beside another name" {
  nf_write_fake_opencode_help "${NF_TEST_TMP}/opencode" \
'SUBCOMMANDS
  upgrade, update    Upgrade OpenCode to the latest or a specific version
  run, web           Start the server and open the web interface'

  run bash -c '
    platform="$1"; bin="$2"
    set --
    source "$platform" > /dev/null
    nf_detect_opencode_serve_command "$bin"
    echo "$NF_OPENCODE_SERVE_COMMAND"
  ' _ "${NF_REPO_ROOT}/lib/platform.sh" "${NF_TEST_TMP}/opencode"

  [ "$status" -eq 0 ]
  [ "$output" = "web" ]
}

@test "the serve-command detector does not mistake a flag for a subcommand" {
  nf_write_fake_opencode_help "${NF_TEST_TMP}/opencode" \
'FLAGS
  -p, --port <port>    Port to listen on
      --serve-static   Serve static assets
      --web            Open a web interface after starting

SUBCOMMANDS
  acp                  Start an Agent Client Protocol server
  upgrade, update      Upgrade OpenCode'

  run bash -c '
    platform="$1"; bin="$2"
    set --
    source "$platform" > /dev/null
    nf_detect_opencode_serve_command "$bin"
  ' _ "${NF_REPO_ROOT}/lib/platform.sh" "${NF_TEST_TMP}/opencode"

  [ "$status" -ne 0 ]
}

@test "the installer directory guard rejects the home directory" {
  make_installer_dir "${HOME}"
  guard "${HOME}"
  [ "$status" -ne 0 ]
}

@test "the installer directory guard rejects an ancestor of home" {
  local parent
  parent="$(dirname "${HOME}")"
  make_installer_dir "${parent}"
  guard "${parent}"
  [ "$status" -ne 0 ]
}

@test "the installer directory guard rejects the filesystem root" {
  guard "/"
  [ "$status" -ne 0 ]
}

@test "the installer directory guard rejects an empty path" {
  guard ""
  [ "$status" -ne 0 ]
}

@test "the installer directory guard rejects a directory that is not an installer" {
  mkdir -p "${NF_TEST_TMP}/not-an-installer"
  guard "${NF_TEST_TMP}/not-an-installer"
  [ "$status" -ne 0 ]
}

@test "the installer directory guard accepts a genuine installer checkout" {
  make_installer_dir "${NF_TEST_TMP}/checkout"
  guard "${NF_TEST_TMP}/checkout"
  [ "$status" -eq 0 ]
}

@test "the installer directory guard ignores a trailing slash" {
  make_installer_dir "${NF_TEST_TMP}/checkout"
  guard "${NF_TEST_TMP}/checkout/"
  [ "$status" -eq 0 ]
}

# ─── Access probe and ancestor grants (lib/platform.sh) ─────────────────────
# Both of these decide whether an installation proceeds, and both were found
# by running the suite on a real Mac: the probe's verdict depended on which
# of stdout and stderr reached the capture first, and the ancestor walk
# failed an install outright when a directory the framework does not own
# refused a change it did not need.

nf_run_probe() {
  local sudo_body="$1" path="${2:-/}"
  run bash -c '
    platform="$1"; body="$2"; target="$3"
    set --
    source "$platform" > /dev/null
    eval "sudo() { ${body}; }"
    nf_acl_account_can probe-acct x "$target"
    echo "rc=$?"
  ' _ "${NF_REPO_ROOT}/lib/platform.sh" "$sudo_body" "$path"
}

@test "the access probe reads an answer that arrives before a shell warning" {
  nf_run_probe "printf 'nf-probe-yes\nshell-init: error retrieving current directory\n'"
  [[ "$output" == *"rc=0"* ]]
}

@test "the access probe reads an answer that arrives after a shell warning" {
  nf_run_probe "printf 'shell-init: error retrieving current directory\nnf-probe-yes\n'"
  [[ "$output" == *"rc=0"* ]]
}

@test "the access probe reports a denial it was actually told" {
  nf_run_probe "printf 'nf-probe-no\n'"
  [[ "$output" == *"rc=1"* ]]
}

@test "the access probe reports could-not-determine when it was told nothing" {
  nf_run_probe "printf 'sudo: unknown user\n'"
  [[ "$output" == *"rc=2"* ]]
}

nf_run_ancestor_grant() {
  local can_body="$1"
  run bash -c '
    platform="$1"; body="$2"
    set --
    source "$platform" > /dev/null
    nf_acl_set() { return 1; }
    nf_path_ancestors() { printf "/\n"; }
    NF_PROBE_CALLS=0
    eval "nf_acl_account_can() { NF_PROBE_CALLS=\$((NF_PROBE_CALLS+1)); ${body}; }"
    nf_acl_grant_ancestors_traverse /some/leaf probe-acct /
    echo "rc=$?"
  ' _ "${NF_REPO_ROOT}/lib/platform.sh" "$can_body"
}

@test "a refused ancestor the account can already walk through does not fail the grant" {
  # The first ask is the skip, which says no, so the grant is attempted and
  # refused; the second is the re-check, which proves the access is there.
  nf_run_ancestor_grant '[ "$NF_PROBE_CALLS" -ge 2 ]'
  [[ "$output" == *"rc=0"* ]]
}

@test "a refused ancestor the account cannot walk through fails the grant" {
  nf_run_ancestor_grant 'return 1'
  [[ "$output" == *"rc=1"* ]]
}

@test "a refused ancestor whose access cannot be proven fails the grant" {
  nf_run_ancestor_grant 'return 2'
  [[ "$output" == *"rc=1"* ]]
}

# ─── Privileged ancestor traverse for the status directory (setup.sh) ──────
# A second implementation of the ancestor walk exists because a real
# installation's status directory lives under /var/log, which the author
# does not own. It carried none of the rules its sibling had, so on macOS it
# asked for an entry on the read-only filesystem root and failed the
# installation over access the account already had.

nf_run_status_traverse() {
  local can_body="$1"
  run bash -c '
    setup="$1"; body="$2"
    set --
    source "$setup" > /dev/null 2>&1
    set +e +u +o pipefail
    NF_OS=macos
    nf_path_ancestors() { printf "/\n"; }
    nf_sa_priv() { return 1; }
    NF_PROBE_CALLS=0
    eval "nf_acl_account_can() { NF_PROBE_CALLS=\$((NF_PROBE_CALLS+1)); ${body}; }"
    rc=0
    nf_health_probe_grant_ancestor_traverse_priv /some/leaf probe-acct 2>/dev/null || rc=$?
    echo "rc=${rc}"
  ' _ "${NF_REPO_ROOT}/setup.sh" "$can_body"
}

@test "the status traverse skips an ancestor the account can already walk through" {
  nf_run_status_traverse 'return 0'
  [[ "$output" == *"rc=0"* ]]
}

@test "the status traverse accepts a refusal on an ancestor it can prove is reachable" {
  nf_run_status_traverse '[ "$NF_PROBE_CALLS" -ge 2 ]'
  [[ "$output" == *"rc=0"* ]]
}

@test "the status traverse fails when a refused ancestor really is unreachable" {
  nf_run_status_traverse 'return 1'
  [[ "$output" == *"rc=1"* ]]
}
