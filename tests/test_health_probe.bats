#!/usr/bin/env bats
# Exercises lib/health_probe.sh's startup-check scan (canon-write-prevention
# Tasks 4.1-4.3) and heartbeat write (service-account-isolation's
# status-and-logging requirement, Task 3.5) against a real throwaway OS
# account and real POSIX ACLs — the same proof standard every other ACL
# claim in this capability is held to: a real operation under a real UID,
# inspected afterward, never a call to an internal predicate.
#
# health_probe.sh is deployed into a directory under the test's own sandbox,
# exactly as setup.sh's install_watcher() deploys it into the novels
# directory in production, rather than sourced from this repository checkout
# directly: a throwaway system account cannot necessarily traverse into this
# checkout (this development host's own $HOME is mode 750), and production
# never expects the agent to read the installer's checkout either — only
# the deployed copy under the novels directory it is actually granted.
#
# Every account/group name is test-unique and distinctly prefixed so a
# failure never collides with, or could ever be mistaken for, the
# production novel-forge-agent account or novel-forge-status group.
# teardown() removes every object a test may have created, unconditionally.

load 'helpers/common'

NF_HP_TEST_ACCOUNT=""
NF_HP_DEPLOY=""
NF_HP_NOVELS=""

setup() {
  nf_require_os_account_support
  nf_sandbox_setup
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  # shellcheck source=lib/lifecycle.sh
  source "${NF_REPO_ROOT}/lib/lifecycle.sh"
  # shellcheck source=lib/ledger.sh
  source "${NF_REPO_ROOT}/lib/ledger.sh"

  NF_HP_TEST_ACCOUNT="nf-test-hp-${BATS_TEST_NUMBER:-0}-$$"
  nf_os_account_create "$NF_HP_TEST_ACCOUNT"

  # Same outer-sandbox fix test_acl_grants.bats already documents: mktemp -d
  # leaves the sandbox root at mode 700, which would block every real-UID
  # check below for a reason that has nothing to do with what this file
  # tests. nf_test_open_ancestors additionally covers macOS's private
  # per-login /var/folders/.../T/ tmp chain, whose ancestors a throwaway
  # account cannot traverse even once the sandbox root itself is open.
  nf_test_open_ancestors "$NF_TEST_TMP"
  chmod 711 "$NF_TEST_TMP"

  NF_HP_DEPLOY="${NF_TEST_TMP}/deploy"
  mkdir -p "$NF_HP_DEPLOY"
  cp "${NF_REPO_ROOT}/lib/health_probe.sh" "${NF_HP_DEPLOY}/health_probe.sh"
  cp "${NF_REPO_ROOT}/lib/platform.sh" "${NF_HP_DEPLOY}/platform.sh"
  cp "${NF_REPO_ROOT}/lib/lifecycle.sh" "${NF_HP_DEPLOY}/lifecycle.sh"
  cp "${NF_REPO_ROOT}/lib/ledger.sh" "${NF_HP_DEPLOY}/ledger.sh"
  chmod 711 "$NF_HP_DEPLOY"
  chmod 644 "${NF_HP_DEPLOY}"/*.sh

  NF_HP_NOVELS="${NF_TEST_TMP}/novels"
  mkdir -p "${NF_HP_NOVELS}/myseries/.forge/staging" \
    "${NF_HP_NOVELS}/myseries/.forge/received" \
    "${NF_HP_NOVELS}/myseries/canon"
  printf 'canon fact\n' > "${NF_HP_NOVELS}/myseries/canon/locks.yaml"
  chmod 711 "$NF_HP_NOVELS"

  nf_acl_grant_tree_read "$NF_HP_NOVELS" "$NF_HP_TEST_ACCOUNT"
  nf_acl_grant_tree_write "${NF_HP_NOVELS}/myseries/.forge/staging" "$NF_HP_TEST_ACCOUNT"
  nf_acl_grant_tree_write "${NF_HP_NOVELS}/myseries/.forge/received" "$NF_HP_TEST_ACCOUNT"
}

teardown() {
  nf_os_account_remove "$NF_HP_TEST_ACCOUNT"
  sudo rm -rf -- "${NF_TEST_TMP:-}" 2> /dev/null || true
  nf_sandbox_teardown
}

# Runs `health_probe.sh check` as the real throwaway account, with a fresh
# per-test status directory the account owns, so the heartbeat write half of
# the check can succeed independently of whatever the scan half finds.
run_check_as_account() {
  local opencode_bin="$1"
  local status_dir="${NF_TEST_TMP}/status-$$-${RANDOM}"

  mkdir -p "$status_dir"
  sudo chown "$NF_HP_TEST_ACCOUNT" "$status_dir"
  # Traversable (not merely owner-accessible) so this test's own later
  # assertions, running as the invoking test user rather than the agent
  # account, can stat the heartbeat; its content stays readable only to the
  # owner (verified with `sudo cat` below), matching the mode the health
  # probe itself sets.
  sudo chmod 711 "$status_dir"

  run sudo -n -u "$NF_HP_TEST_ACCOUNT" env \
    HOME="$NF_TEST_TMP" \
    NF_NOVELS_DIR="$NF_HP_NOVELS" \
    NF_OPENCODE="$opencode_bin" \
    NF_HEALTH_STATUS_DIR="$status_dir" \
    bash "${NF_HP_DEPLOY}/health_probe.sh" check

  NF_HP_LAST_STATUS_DIR="$status_dir"
}

make_fake_binary() {
  local bin="${NF_TEST_TMP}/opencode-$$-${RANDOM}"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$bin"
  chmod 700 "$bin"
  printf '%s' "$bin"
}

# ─── 4.1-4.3: the scan ───────────────────────────────────────────────────────

@test "the startup check passes and writes a heartbeat when only enumerated areas are writable" {
  local bin
  bin="$(make_fake_binary)"
  nf_acl_grant_binary_read_execute "$bin" "$NF_HP_TEST_ACCOUNT"

  run_check_as_account "$bin"

  [ "$status" -eq 0 ]
  [ -f "${NF_HP_LAST_STATUS_DIR}/heartbeat" ]
  [ "$(nf_file_owner_user "${NF_HP_LAST_STATUS_DIR}/heartbeat")" = "$NF_HP_TEST_ACCOUNT" ]
  [ "$(nf_file_mode "${NF_HP_LAST_STATUS_DIR}/heartbeat")" = "640" ]
  [[ "$(sudo cat "${NF_HP_LAST_STATUS_DIR}/heartbeat")" == ok\ * ]]
}

@test "a reconciliation drift is reported but does not block startup" {
  local bin document
  bin="$(make_fake_binary)"
  nf_acl_grant_binary_read_execute "$bin" "$NF_HP_TEST_ACCOUNT"
  printf '%s\n' 'name: Test Series' > "${NF_HP_NOVELS}/myseries/SERIES.yaml"
  document="${NF_HP_NOVELS}/myseries/canon/characters.md"
  printf '%s\n' '---' 'status: accepted' '---' 'Character fact' > "$document"

  NF_LEDGER_DOCUMENT_PATH="canon/characters.md"
  NF_LEDGER_CONTENT_HASH="$(nf_sha256 "$document")"
  NF_LEDGER_PRIOR_STATE="proposed"
  NF_LEDGER_NEW_STATE="accepted"
  NF_LEDGER_ACTOR="author"
  NF_LEDGER_CONFIRMATION_REF="confirmation"
  NF_LEDGER_TRANSACTION_ID="promotion"
  NF_LEDGER_SOURCE_ARTEFACT="artefact"
  NF_LEDGER_SUPERSEDED_BY=""
  nf_ledger_append "${NF_HP_NOVELS}/myseries"
  printf '%s\n' 'An author edit' >> "$document"

  run_check_as_account "$bin"

  [ "$status" -eq 0 ]
  [ -f "${NF_HP_LAST_STATUS_DIR}/heartbeat" ]
  [[ "$output" == *"myseries/canon/characters.md: content_disagreement"* ]]
  [[ "$output" == *"1 tracked document(s), 0 agreement(s), 1 disagreement(s)"* ]]
}

@test "the startup check fails and names the specific path when a protected path is writable beyond enumerated" {
  local bin
  bin="$(make_fake_binary)"
  nf_acl_grant_binary_read_execute "$bin" "$NF_HP_TEST_ACCOUNT"

  # Task 4.1's failure case: canon is supposed to be read-only, so grant it
  # write directly, simulating a mis-grant the probe must catch.
  nf_acl_set "${NF_HP_NOVELS}/myseries/canon/locks.yaml" "$NF_HP_TEST_ACCOUNT" write

  run_check_as_account "$bin"

  [ "$status" -ne 0 ]
  [[ "$output" == *"locks.yaml"* ]]
  [[ "$output" == *"protected_path_writable"* ]]
  [ ! -e "${NF_HP_LAST_STATUS_DIR}/heartbeat" ]
}

@test "the startup check fails and names the binary when it is writable beyond read-execute" {
  local bin
  bin="$(make_fake_binary)"
  # Task 4.2's failure case: the binary is supposed to be read+execute only.
  nf_acl_set "$bin" "$NF_HP_TEST_ACCOUNT" write

  run_check_as_account "$bin"

  [ "$status" -ne 0 ]
  [[ "$output" == *"$bin"* ]]
  [[ "$output" == *"off_repository_writable"* ]]
  [ ! -e "${NF_HP_LAST_STATUS_DIR}/heartbeat" ]
}

# ─── 3.5: heartbeat and log are group-readable, not world-readable ──────────

@test "a passing check writes a heartbeat the status group can read, and an unrelated account cannot" {
  local bin status_group reader outsider status_dir
  bin="$(make_fake_binary)"
  nf_acl_grant_binary_read_execute "$bin" "$NF_HP_TEST_ACCOUNT"

  status_group="${NF_HP_TEST_ACCOUNT}-status"
  reader="${NF_HP_TEST_ACCOUNT}-reader"
  outsider="${NF_HP_TEST_ACCOUNT}-outsider"
  nf_os_group_create "$status_group"
  nf_os_account_create "$reader"
  nf_os_account_add_to_group "$reader" "$status_group"
  nf_os_account_create "$outsider"

  status_dir="${NF_TEST_TMP}/status-group-$$"
  mkdir -p "$status_dir"
  sudo chown "${NF_HP_TEST_ACCOUNT}:${status_group}" "$status_dir"
  sudo chmod 2750 "$status_dir"
  chmod 711 "$NF_TEST_TMP"

  run sudo -n -u "$NF_HP_TEST_ACCOUNT" env \
    HOME="$NF_TEST_TMP" \
    NF_NOVELS_DIR="$NF_HP_NOVELS" \
    NF_OPENCODE="$bin" \
    NF_HEALTH_STATUS_DIR="$status_dir" \
    bash "${NF_HP_DEPLOY}/health_probe.sh" check
  [ "$status" -eq 0 ]

  # A member only of the status group can read the heartbeat the agent just
  # wrote — real group-readability, not merely "the file was created."
  run sudo -n -u "$reader" cat "${status_dir}/heartbeat"
  [ "$status" -eq 0 ]
  [[ "$output" == ok\ * ]]

  # An account in neither the agent's own group nor the status group cannot.
  run sudo -n -u "$outsider" cat "${status_dir}/heartbeat"
  [ "$status" -ne 0 ]

  nf_os_account_remove "$reader"
  nf_os_account_remove "$outsider"
  nf_os_group_remove "$status_group"
}

# ─── `novel-forge status`'s read side ───────────────────────────────────────

@test "status reports no heartbeat recorded when none exists yet" {
  local status_dir="${NF_TEST_TMP}/status-empty"
  mkdir -p "$status_dir"

  run env NF_HEALTH_STATUS_DIR="$status_dir" \
    bash "${NF_HP_DEPLOY}/health_probe.sh" status

  [ "$status" -ne 0 ]
  [[ "$output" == *"no heartbeat recorded yet"* ]]
}

@test "status reports the heartbeat and a recent log tail once both exist" {
  local status_dir="${NF_TEST_TMP}/status-filled"
  mkdir -p "$status_dir"
  printf 'ok 2026-01-01T00:00:00Z\n' > "${status_dir}/heartbeat"
  printf 'line one\nline two\n' > "${status_dir}/opencode.log"

  run env NF_HEALTH_STATUS_DIR="$status_dir" \
    bash "${NF_HP_DEPLOY}/health_probe.sh" status

  [ "$status" -eq 0 ]
  [[ "$output" == *"ok 2026-01-01T00:00:00Z"* ]]
  [[ "$output" == *"line two"* ]]
}
