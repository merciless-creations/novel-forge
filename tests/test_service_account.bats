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
  getent passwd "$1" | awk -F: '{print $7}'
}

account_shadow_field() {
  sudo getent shadow "$1" | awk -F: '{print $2}'
}

account_gecos() {
  getent passwd "$1" | awk -F: '{print $5}'
}

@test "creating the service account produces a system account, a locked non-interactive shell, and a marked state directory" {
  local rc=0
  nf_service_account_ensure || rc=$?
  [ "$rc" -eq 0 ]
  [ "$NF_SERVICE_ACCOUNT_RESULT" = "created" ]

  id -u "$NF_SERVICE_ACCOUNT_NAME" > /dev/null
  [ "$(id -u "$NF_SERVICE_ACCOUNT_NAME")" -lt 1000 ]
  case "$(account_shell "$NF_SERVICE_ACCOUNT_NAME")" in
    */nologin) : ;;
    *) false ;;
  esac
  case "$(account_shadow_field "$NF_SERVICE_ACCOUNT_NAME")" in
    '!'*) : ;;
    *) false ;;
  esac

  [ -d "$NF_SERVICE_ACCOUNT_HOME" ]
  [ "$(stat -c '%a' "$NF_SERVICE_ACCOUNT_HOME")" = "700" ]
  [ "$(stat -c '%U' "$NF_SERVICE_ACCOUNT_HOME")" = "$NF_SERVICE_ACCOUNT_NAME" ]
  sudo test -f "${NF_SERVICE_ACCOUNT_HOME}/.novel-forge-owner"

  [ "$(marker_get owned_service_account_name)" = "$NF_SERVICE_ACCOUNT_NAME" ]
  [ "$(marker_get owned_service_account_uid)" = "$(id -u "$NF_SERVICE_ACCOUNT_NAME")" ]
  [ -n "$(marker_get owned_service_account_token)" ]
  [ "$(account_gecos "$NF_SERVICE_ACCOUNT_NAME")" = "$(marker_get owned_service_account_token)" ]

  getent group "$NF_SERVICE_STATUS_GROUP" > /dev/null
  [ "$(marker_get owned_service_status_group_gid)" = "$(getent group "$NF_SERVICE_STATUS_GROUP" | awk -F: '{print $3}')" ]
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
  # non-locked password hash (not usermod -U, which refuses to unlock a
  # hash-less "!" field because that would leave the account passwordless)
  # and an interactive shell.
  sudo usermod -s /bin/bash -p '$6$fakesalt$abcdefghijklmnopqrstuvwxyz0123456789' \
    "$NF_SERVICE_ACCOUNT_NAME"

  local rc=0
  nf_service_account_ensure || rc=$?
  [ "$rc" -eq 0 ]
  [ "$NF_SERVICE_ACCOUNT_RESULT" = "hardened" ]
  [ "$(id -u "$NF_SERVICE_ACCOUNT_NAME")" = "$first_uid" ]
  [ "$(marker_get owned_service_account_token)" = "$first_token" ]
  case "$(account_shell "$NF_SERVICE_ACCOUNT_NAME")" in
    */nologin) : ;;
    *) false ;;
  esac
  case "$(account_shadow_field "$NF_SERVICE_ACCOUNT_NAME")" in
    '!'*) : ;;
    *) false ;;
  esac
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
  NF_SERVICE_ACCOUNT_HOME="/var/lib/${NF_SA_TEST_ID}"
  sudo mkdir -p "$NF_SERVICE_ACCOUNT_HOME"
  sudo chown root:root "$NF_SERVICE_ACCOUNT_HOME"
  sudo chmod 755 "$NF_SERVICE_ACCOUNT_HOME"

  local rc=0
  nf_service_account_ensure || rc=$?
  [ "$rc" -ne 0 ]
  [ "$NF_SA_FAIL_REASON" = "state_dir_failed" ]

  [ "$(stat -c '%a' "$NF_SERVICE_ACCOUNT_HOME")" = "755" ]
  [ "$(stat -c '%U' "$NF_SERVICE_ACCOUNT_HOME")" = "root" ]
  sudo test ! -e "${NF_SERVICE_ACCOUNT_HOME}/.novel-forge-owner"
}

@test "a status group Novel Forge did not create is left unmodified and installation fails closed" {
  sudo groupadd --system "$NF_SERVICE_STATUS_GROUP"
  local gid_before
  gid_before="$(getent group "$NF_SERVICE_STATUS_GROUP" | awk -F: '{print $3}')"

  local rc=0
  nf_service_account_ensure || rc=$?
  [ "$rc" -ne 0 ]
  [ "$NF_SA_FAIL_REASON" = "name_conflict" ]
  [ "$(getent group "$NF_SERVICE_STATUS_GROUP" | awk -F: '{print $3}')" = "$gid_before" ]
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
  build_minimal_path "$fake_bin" \
    uname bash sudo usermod groupadd id getent awk cat tee chmod chown mkdir dirname grep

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
  [[ "$output" == "missing_tooling|"*"useradd"* ]]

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
  sudo groupdel "$NF_SERVICE_STATUS_GROUP"
  sudo groupadd --gid "$new_gid" "$NF_SERVICE_STATUS_GROUP"
  [ "$(getent group "$NF_SERVICE_STATUS_GROUP" | awk -F: '{print $3}')" = "$new_gid" ]

  local rc=0
  nf_sa_verify_group_owned "$NF_SERVICE_STATUS_GROUP" owned_service_status_group_gid || rc=$?
  [ "$rc" -ne 0 ]
  [ "$NF_SA_OWNERSHIP_STATE" = "unowned" ]
}
