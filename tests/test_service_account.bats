#!/usr/bin/env bats
# Exercises lib/service_account.sh against real OS accounts, groups, and
# directories under /var — the one suite in this project that deliberately
# reaches outside the sandboxed HOME every other suite is confined to,
# because the thing under test (service-account-isolation's ownership-proof
# and fail-closed guarantees) cannot be proven against anything less than a
# real account. Every account/group/directory name is test-unique and
# distinctly prefixed so a failure never collides with, or could ever be
# mistaken for, the production novel-forge-agent account. teardown() removes
# every object a test may have created, unconditionally, so a failing test
# still leaves the host clean.
#
# Functions under test communicate results through globals
# (NF_SERVICE_ACCOUNT_RESULT, NF_SA_FAIL_REASON, ...) rather than exit status
# alone. Bats' `run` forks a subshell to capture output, so a global a
# function sets during `run cmd` never reaches the test afterward; every
# assertion here that reads one of those globals therefore calls the
# function directly and captures its exit status into a local instead of
# using `run`.

load 'helpers/common'

NF_SA_TEST_ID=""

setup() {
  nf_require_os_account_support
  nf_sandbox_setup
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  # shellcheck source=lib/version.sh
  source "${NF_REPO_ROOT}/lib/version.sh"

  NF_SA_TEST_ID="nf-test-sa-${BATS_TEST_NUMBER:-0}-$$"
  # Exported, not just assigned: two tests below invoke a nested `bash -c`
  # to exercise a restricted PATH, and an unexported value here would leave
  # that subshell silently defaulting to the real novel-forge-agent name —
  # a mistake this suite made once already and must never repeat.
  export NF_SERVICE_ACCOUNT_NAME="$NF_SA_TEST_ID"
  export NF_SERVICE_ACCOUNT_GROUP="$NF_SA_TEST_ID"
  export NF_SERVICE_STATUS_GROUP="${NF_SA_TEST_ID}-status"
  unset NF_SERVICE_ACCOUNT_HOME
  # shellcheck source=lib/service_account.sh
  source "${NF_REPO_ROOT}/lib/service_account.sh"
  export NF_SERVICE_ACCOUNT_HOME
}

teardown() {
  nf_os_account_remove "$NF_SERVICE_ACCOUNT_NAME"
  nf_os_group_remove "$NF_SERVICE_ACCOUNT_GROUP"
  nf_os_group_remove "$NF_SERVICE_STATUS_GROUP"
  # /var/lib/... is Linux's NF_SERVICE_ACCOUNT_HOME shape; /var/... (no
  # "lib") is macOS's, per lib/service_account.sh's own platform branch.
  case "$NF_SERVICE_ACCOUNT_HOME" in
    /var/lib/nf-test-sa-* | /var/nf-test-sa-*) sudo rm -rf -- "$NF_SERVICE_ACCOUNT_HOME" ;;
  esac
  nf_sandbox_teardown
}

account_shell() {
  if [[ "$NF_OS" == "linux" ]]; then
    getent passwd "$1" | awk -F: '{print $7}'
  else
    nf_sa_dscl_read "/Users/${1}" UserShell
  fi
}

# "Locked" means a different field entirely per platform (shadow(5)'s '!'
# prefix on Linux; the literal no-valid-password marker '*' in dscl's
# Password attribute on macOS, exactly as nf_sa_harden_account_macos writes
# it) — asserting the thing that is actually true on each platform rather
# than forcing one shared representation.
account_locked() {
  if [[ "$NF_OS" == "linux" ]]; then
    case "$(sudo getent shadow "$1" | awk -F: '{print $2}')" in
      '!'*) return 0 ;;
      *) return 1 ;;
    esac
  else
    [[ "$(nf_sa_dscl_read "/Users/${1}" Password)" == '*' ]]
  fi
}

@test "creating the service account produces a system account, a locked non-interactive shell, and a marked state directory" {
  local rc=0
  nf_service_account_ensure || rc=$?
  [ "$rc" -eq 0 ]
  [ "$NF_SERVICE_ACCOUNT_RESULT" = "created" ]

  id -u "$NF_SERVICE_ACCOUNT_NAME" > /dev/null
  [ "$(id -u "$NF_SERVICE_ACCOUNT_NAME")" -lt 1000 ]
  # nf_sa_nologin_shell falls back to /bin/false or /usr/bin/false when no
  # nologin binary exists (true of every macOS host, and some minimal Linux
  # ones), so a shell ending in either name is the real non-interactive
  # contract, not just */nologin.
  case "$(account_shell "$NF_SERVICE_ACCOUNT_NAME")" in
    */nologin | */false) : ;;
    *) false ;;
  esac
  account_locked "$NF_SERVICE_ACCOUNT_NAME"

  [ -d "$NF_SERVICE_ACCOUNT_HOME" ]
  [ "$(nf_file_mode "$NF_SERVICE_ACCOUNT_HOME")" = "700" ]
  [ "$(nf_file_owner_user "$NF_SERVICE_ACCOUNT_HOME")" = "$NF_SERVICE_ACCOUNT_NAME" ]
  sudo test -f "${NF_SERVICE_ACCOUNT_HOME}/.novel-forge-owner"

  [ "$(marker_get owned_service_account_name)" = "$NF_SERVICE_ACCOUNT_NAME" ]
  [ "$(marker_get owned_service_account_uid)" = "$(id -u "$NF_SERVICE_ACCOUNT_NAME")" ]
  [ -n "$(marker_get owned_service_account_token)" ]
  [ "$(nf_sa_account_token "$NF_SERVICE_ACCOUNT_NAME")" = "$(marker_get owned_service_account_token)" ]

  nf_sa_group_exists "$NF_SERVICE_STATUS_GROUP"
  [ "$(marker_get owned_service_status_group_gid)" = "$(nf_sa_group_gid "$NF_SERVICE_STATUS_GROUP")" ]
  id -nG "$(id -un)" | tr ' ' '\n' | grep -qxF "$NF_SERVICE_STATUS_GROUP"
}

@test "login as the service account is refused" {
  nf_service_account_ensure

  run sudo -n su - "$NF_SERVICE_ACCOUNT_NAME" -c true
  [ "$status" -ne 0 ]
}

@test "re-running against an owned account hardens it instead of recreating it" {
  nf_service_account_ensure
  local first_uid first_token
  first_uid="$(id -u "$NF_SERVICE_ACCOUNT_NAME")"
  first_token="$(marker_get owned_service_account_token)"

  # Weaken the hardened shape without touching the ownership token: a real,
  # non-locked password and an interactive shell. Linux: usermod -p a real
  # hash (not usermod -U, which refuses to unlock a hash-less "!" field
  # because that would leave the account passwordless). macOS has no
  # equivalent "unlock" refusal to dodge — Password is just a dscl
  # attribute — so it writes a real-looking value directly.
  if [[ "$NF_OS" == "linux" ]]; then
    sudo usermod -s /bin/bash -p '$6$fakesalt$abcdefghijklmnopqrstuvwxyz0123456789' \
      "$NF_SERVICE_ACCOUNT_NAME"
  else
    sudo dscl . -create "/Users/${NF_SERVICE_ACCOUNT_NAME}" UserShell /bin/bash
    sudo dscl . -create "/Users/${NF_SERVICE_ACCOUNT_NAME}" Password 'not-a-lock-marker'
  fi

  local rc=0
  nf_service_account_ensure || rc=$?
  [ "$rc" -eq 0 ]
  [ "$NF_SERVICE_ACCOUNT_RESULT" = "hardened" ]
  [ "$(id -u "$NF_SERVICE_ACCOUNT_NAME")" = "$first_uid" ]
  [ "$(marker_get owned_service_account_token)" = "$first_token" ]
  case "$(account_shell "$NF_SERVICE_ACCOUNT_NAME")" in
    */nologin | */false) : ;;
    *) false ;;
  esac
  account_locked "$NF_SERVICE_ACCOUNT_NAME"
}

@test "an account with the expected name that Novel Forge did not create is left completely unmodified" {
  nf_os_account_create_foreign "$NF_SERVICE_ACCOUNT_NAME" "$NF_SERVICE_ACCOUNT_GROUP" "someone else's account"

  local rc=0
  nf_service_account_ensure || rc=$?
  [ "$rc" -ne 0 ]
  [ "$NF_SA_FAIL_REASON" = "name_conflict" ]

  if [[ "$NF_OS" == "linux" ]]; then
    [ "$(account_shell "$NF_SERVICE_ACCOUNT_NAME")" = "/bin/bash" ]
  fi
  # nf_sa_account_token() already reads GECOS (Linux) or RealName (macOS) —
  # the exact comment/token field nf_sa_verify_account_owned() itself checks.
  [ "$(nf_sa_account_token "$NF_SERVICE_ACCOUNT_NAME")" = "someone else's account" ]
  [ -z "$(marker_get owned_service_account_name 2> /dev/null || true)" ]
}

@test "a pre-existing state directory without the ownership marker is left unmodified" {
  # /var/lib/... is Linux's NF_SERVICE_ACCOUNT_HOME shape; /var/... (no
  # "lib") is macOS's, per lib/service_account.sh's own platform branch —
  # the same distinction this suite's own teardown() already keys off.
  if [[ "$NF_OS" == "linux" ]]; then
    NF_SERVICE_ACCOUNT_HOME="/var/lib/${NF_SA_TEST_ID}"
  else
    NF_SERVICE_ACCOUNT_HOME="/var/${NF_SA_TEST_ID}"
  fi
  # root's primary group is named "root" on Linux but "wheel" on macOS (both
  # GID 0); "root:root" is an unrecognised group there and chown refuses it
  # outright, which failed this test before root ever owned anything.
  local root_group="root"
  [[ "$NF_OS" == "macos" ]] && root_group="wheel"
  sudo mkdir -p "$NF_SERVICE_ACCOUNT_HOME"
  sudo chown "root:${root_group}" "$NF_SERVICE_ACCOUNT_HOME"
  sudo chmod 755 "$NF_SERVICE_ACCOUNT_HOME"

  local rc=0
  nf_service_account_ensure || rc=$?
  [ "$rc" -ne 0 ]
  [ "$NF_SA_FAIL_REASON" = "state_dir_failed" ]

  [ "$(nf_file_mode "$NF_SERVICE_ACCOUNT_HOME")" = "755" ]
  [ "$(nf_file_owner_user "$NF_SERVICE_ACCOUNT_HOME")" = "root" ]
  sudo test ! -e "${NF_SERVICE_ACCOUNT_HOME}/.novel-forge-owner"
}

@test "a status group Novel Forge did not create is left unmodified and installation fails closed" {
  nf_os_group_create "$NF_SERVICE_STATUS_GROUP"
  local gid_before
  gid_before="$(nf_sa_group_gid "$NF_SERVICE_STATUS_GROUP")"

  local rc=0
  nf_service_account_ensure || rc=$?
  [ "$rc" -ne 0 ]
  [ "$NF_SA_FAIL_REASON" = "name_conflict" ]
  [ "$(nf_sa_group_gid "$NF_SERVICE_STATUS_GROUP")" = "$gid_before" ]
  ! id -nG "$(id -un)" | tr ' ' '\n' | grep -qxF "$NF_SERVICE_STATUS_GROUP"
}

# Builds a minimal PATH containing only the real binaries named, resolved
# through `command -v` (one canonical path each, so a merged-usr system
# where /bin is a symlink to /usr/bin never tries to link the same
# destination twice).
build_minimal_path() {
  local dest="$1"
  shift
  local tool src

  mkdir -p "$dest"
  for tool in "$@"; do
    src="$(command -v "$tool" 2> /dev/null)" || continue
    ln -sf "$src" "${dest}/${tool}"
  done
}

@test "missing administrator privilege fails closed without attempting any command" {
  local fake_bin="${NF_TEST_TMP}/no-sudo-bin"
  build_minimal_path "$fake_bin" \
    uname bash useradd usermod groupadd id getent awk cat tee chmod chown mkdir dirname grep

  run env PATH="$fake_bin" bash -c '
    source "'"${NF_REPO_ROOT}"'/lib/platform.sh" > /dev/null
    source "'"${NF_REPO_ROOT}"'/lib/version.sh"
    source "'"${NF_REPO_ROOT}"'/lib/service_account.sh"
    nf_service_account_ensure
    ec=$?
    printf "%s\n" "$NF_SA_FAIL_REASON"
    exit "$ec"
  '
  [ "$status" -ne 0 ]
  [ "$output" = "missing_privilege" ]

  ! id -u "$NF_SERVICE_ACCOUNT_NAME" > /dev/null 2>&1
}

@test "missing account-management tooling fails closed naming the missing tool" {
  local fake_bin="${NF_TEST_TMP}/partial-bin"
  local missing_tool
  # nf_sa_tooling_ok checks its tool list in order and reports the first
  # absent one; each branch here omits exactly that first-checked tool
  # (useradd on Linux, dscl on macOS) so the assertion below proves the
  # detail names the real gap rather than an arbitrary one.
  if [[ "$NF_OS" == "linux" ]]; then
    missing_tool="useradd"
    build_minimal_path "$fake_bin" \
      uname bash sudo usermod groupadd id getent awk cat tee chmod chown mkdir dirname grep
  else
    missing_tool="dscl"
    build_minimal_path "$fake_bin" \
      uname bash sudo dseditgroup id awk cat tee chmod chown mkdir dirname grep
  fi

  run env PATH="$fake_bin" bash -c '
    source "'"${NF_REPO_ROOT}"'/lib/platform.sh" > /dev/null
    source "'"${NF_REPO_ROOT}"'/lib/version.sh"
    source "'"${NF_REPO_ROOT}"'/lib/service_account.sh"
    nf_service_account_ensure
    ec=$?
    printf "%s|%s\n" "$NF_SA_FAIL_REASON" "$NF_SA_FAIL_DETAIL"
    exit "$ec"
  '
  [ "$status" -ne 0 ]
  [[ "$output" == "missing_tooling|"*"${missing_tool}"* ]]

  ! id -u "$NF_SERVICE_ACCOUNT_NAME" > /dev/null 2>&1
}

@test "the group ownership check rejects a status group whose GID drifted from the install record" {
  nf_service_account_ensure
  local original_gid new_gid
  original_gid="$(marker_get owned_service_status_group_gid)"

  # groupadd reuses the lowest free GID, which is this same GID the moment
  # after it is deleted — an explicit, far-away GID is what actually proves
  # drift instead of silently reallocating the identical one.
  new_gid=$((original_gid + 10000))
  nf_os_group_remove "$NF_SERVICE_STATUS_GROUP"
  nf_os_group_create_with_gid "$NF_SERVICE_STATUS_GROUP" "$new_gid"
  [ "$(nf_sa_group_gid "$NF_SERVICE_STATUS_GROUP")" = "$new_gid" ]

  local rc=0
  nf_sa_verify_group_owned "$NF_SERVICE_STATUS_GROUP" owned_service_status_group_gid || rc=$?
  [ "$rc" -ne 0 ]
  [ "$NF_SA_OWNERSHIP_STATE" = "unowned" ]
}

# ─── OpenCode credential staging ────────────────────────────────────────────
# Real throwaway account, real sudo-driven file ownership — the same
# justification as every other test in this file: a chmod/chown ownership
# claim cannot be proven by inspecting the code, only by a real kernel
# answering a real stat(2) as a real, different UID.

stage_fake_author_credential() {
  mkdir -p "${HOME}/.local/share/opencode"
  printf '%s\n' "$1" > "${HOME}/.local/share/opencode/auth.json"
}

@test "staging the OpenCode credential produces an agent-owned, mode-600 copy with identical content" {
  nf_service_account_ensure
  stage_fake_author_credential '{"anthropic":{"type":"api","key":"test-secret-value"}}'

  local rc=0
  nf_service_account_stage_opencode_credential || rc=$?
  [ "$rc" -eq 0 ]
  [ "$NF_SA_CREDENTIAL_STAGE_RESULT" = "staged" ]

  local dest="${NF_SERVICE_ACCOUNT_HOME}/.local/share/opencode/auth.json"
  sudo test -f "$dest"
  [ "$(nf_sudo_file_owner_mode "$dest")" = "${NF_SERVICE_ACCOUNT_NAME}:600" ]
  [ "$(sudo cat "$dest")" = "$(cat "${HOME}/.local/share/opencode/auth.json")" ]
  # The proven-recipe pitfall this guards against: install -d only chowns the
  # leaf directory it is told to create, leaving .local and .local/share
  # root-owned unless something fixes them afterward, and OpenCode then fails
  # with EACCES the moment it tries to create .local/state next to this.
  [ "$(nf_sudo_file_owner "${NF_SERVICE_ACCOUNT_HOME}/.local")" = "$NF_SERVICE_ACCOUNT_NAME" ]
  [ "$(nf_sudo_file_owner "${NF_SERVICE_ACCOUNT_HOME}/.local/share")" = "$NF_SERVICE_ACCOUNT_NAME" ]
  [ "$(nf_sudo_file_owner "$(dirname "$dest")")" = "$NF_SERVICE_ACCOUNT_NAME" ]
}

@test "staging without an author credential is reported, not treated as a failure" {
  nf_service_account_ensure

  local rc=0
  nf_service_account_stage_opencode_credential || rc=$?
  [ "$rc" -eq 0 ]
  [ "$NF_SA_CREDENTIAL_STAGE_RESULT" = "absent" ]
  sudo test ! -e "${NF_SERVICE_ACCOUNT_HOME}/.local/share/opencode/auth.json"
}

@test "re-staging is idempotent and refreshes a changed author credential" {
  nf_service_account_ensure
  stage_fake_author_credential first-credential-value
  nf_service_account_stage_opencode_credential
  local dest="${NF_SERVICE_ACCOUNT_HOME}/.local/share/opencode/auth.json"
  [ "$(sudo cat "$dest")" = first-credential-value ]

  # The copy goes stale the moment the author re-authenticates; re-running
  # (what install/--repair/every upgrade do) is the only thing that notices.
  stage_fake_author_credential second-credential-value

  local rc=0
  nf_service_account_stage_opencode_credential || rc=$?
  [ "$rc" -eq 0 ]
  [ "$NF_SA_CREDENTIAL_STAGE_RESULT" = "staged" ]
  [ "$(sudo cat "$dest")" = second-credential-value ]
  [ "$(nf_sudo_file_owner_mode "$dest")" = "${NF_SERVICE_ACCOUNT_NAME}:600" ]
}
