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
  --help)
    cat <<'HELP'
Commands:
  opencode web                 start opencode server and open web interface
  opencode serve               starts a headless opencode server
HELP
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
  list)
    if [[ -e "${state}/${2}" ]]; then
      printf '{\n\t"PID" = 4242;\n\t"LastExitStatus" = 0;\n};\n'
    else
      exit 1
    fi
    ;;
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

  # The surface probe asks an HTTP server on the configured port whether it
  # answers. No service is really started here, so this stub stands in for
  # the one real editor; the unstubbed proof is tests/container-install.sh,
  # where a real systemd starts a real OpenCode on a real port.
  cat > "${NF_E2E_BIN}/curl" <<'STUB'
#!/usr/bin/env bash
printf '%s' "${NF_E2E_SURFACE_CODE:-200}"
exit 0
STUB

  chmod +x "${NF_E2E_BIN}/opencode" "${NF_E2E_BIN}/systemctl" \
    "${NF_E2E_BIN}/launchctl" "${NF_E2E_BIN}/docker" "${NF_E2E_BIN}/curl"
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

  # enforce-canon-os-boundary Task 3.1-3.5: the managed OpenCode service's
  # system unit, and its heartbeat/log directory, live at fixed real-system
  # paths (/etc/systemd/system, /Library/LaunchDaemons, /var/log/...) by
  # design, reached only through nf_sa_priv/sudo. Sandboxed here for the
  # same reason account creation and ACL grants are stubbed below: this
  # harness must never touch the test runner's actual host.
  NF_OPENCODE_SERVICE_DIR="${HOME}/.e2e-system-services"
  NF_HEALTH_STATUS_DIR="${HOME}/.e2e-health-status"
  # The real settle-and-recheck window (lib/verification.sh) would otherwise
  # add several real seconds of sleep per verified service to every run of
  # this suite; a stubbed environment has nothing that actually flaps.
  NF_SERVICE_SETTLE_TIMEOUT=0

  sed_i() {
    local expression="$1"
    local file="$2"
    local tmp="${file}.sed.$$"

    sed "$expression" "$file" > "$tmp" && mv "$tmp" "$file"
  }
  preflight() { :; }
  resolve_optional_components() { :; }
  install_system_deps() { :; }
  # Real account creation needs administrator privilege this harness does not
  # have and must not touch the test runner's actual OS accounts; metadata
  # capture is left real because it is read-only and confined to the
  # sandboxed HOME.
  nf_service_account_provision() { :; }
  # Granting a real ACL needs a real service account, which the stub above
  # never creates on the test runner's actual host; this stays stubbed for
  # the same reason nf_service_account_provision is.
  nf_service_account_apply_acls() { :; }
  # The managed OpenCode service's system unit needs administrator
  # privilege to write and enable, exactly like account creation and ACL
  # grants above; stubbed for the identical reason, not because this
  # harness is avoiding coverage. install_systemd_services()/
  # install_launchd_services()'s watcher half stays real and exercises the
  # harness's fake systemctl/launchctl on PATH above.
  install_opencode_systemd_service() { :; }
  install_opencode_launchd_daemon() { :; }
  # Task Group 11's migration conversion step calls the two functions above
  # plus nf_verify_managed_services and real systemctl/launchctl disable and
  # daemon-reload calls against the system unit path; stubbed as a whole for
  # the identical host-safety reason, not because the production migration
  # skips this step. The real conversion (stop legacy, install system unit,
  # verify, remove legacy) is covered by lib/migrations.sh's own tests.
  nf_migrate_opencode_service_to_system_account() { :; }
  # Uninstall's privileged half mirrors the install half stubbed above:
  # restoring recorded ACLs and withdrawing the service account both need
  # administrator privilege and the real OS account this harness never
  # creates, and neither tool exists on every platform this suite runs on.
  # The artefact removal and content-preservation logic these tests exist
  # to check stays real.
  uninstall_restore_protected_metadata() { :; }
  uninstall_service_account() { :; }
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
  }
  configure_git_identity() {
    git -C "$NF_NOVELS_DIR" config user.name 'E2E Author'
    git -C "$NF_NOVELS_DIR" config user.email 'author@example.invalid'
  }
  prompt_yes_no() { [[ "${NF_E2E_CONFIRM:-yes}" == yes ]]; }
  is_removable_installer_dir() { return 1; }
}
