#!/usr/bin/env bats
# Exercises lib/watcher.sh's ACL normaliser (enforce-canon-os-boundary Tasks
# 2.16, 2.20-2.22) against a real throwaway OS account and real POSIX ACLs.
# The central scenario here — a file moved rather than created directly into
# a protected tree does not inherit a directory's default ACL, and only the
# author-owned watcher, never the agent-UID probe, can repair that — is
# exactly the gap design.md calls "the normal case, not an edge case" for a
# working novelist. Every account name is test-unique and distinctly
# prefixed; teardown() removes it and any content it created unconditionally.

load 'helpers/common'
load 'helpers/fixtures'

NF_NORM_TEST_ACCOUNT=""

setup() {
  nf_require_os_account_support
  nf_sandbox_setup
  nf_load_intake_lib

  NF_NORM_TEST_ACCOUNT="nf-test-norm-${BATS_TEST_NUMBER:-0}-$$"
  nf_os_account_create "$NF_NORM_TEST_ACCOUNT"
  # macOS manages the runner's temporary root and does not grant another
  # account traverse through it from a mode bit alone; see the helper.
  nf_test_open_ancestors "$NF_TEST_TMP"
  chmod 711 "$NF_TEST_TMP"

  export NF_SERVICE_ACCOUNT_NAME="$NF_NORM_TEST_ACCOUNT"
  export NF_WATCHER_ACL_INTERVAL=240
  # shellcheck source=lib/watcher.sh
  source "${NF_REPO_ROOT}/lib/watcher.sh"
}

teardown() {
  nf_os_account_remove "$NF_NORM_TEST_ACCOUNT"
  sudo rm -rf -- "${NF_TEST_TMP:-}" 2> /dev/null || true
  nf_sandbox_teardown
}

account_can() {
  local flag="$1" path="$2"
  local probe=0
  nf_acl_account_can "$NF_NORM_TEST_ACCOUNT" "$flag" "$path" || probe=$?
  if [[ $probe -eq 2 ]]; then
    echo "probe could not run as ${NF_NORM_TEST_ACCOUNT}: ${NF_ACL_PROBE_DETAIL}" >&2
    return 1
  fi
  return "$probe"
}

# See tests/test_acl_grants.bats's identical helper for why a bare
# `! account_can ...` line never actually fails a bats test.
account_cannot() {
  local flag="$1" path="$2"
  run nf_acl_account_can "$NF_NORM_TEST_ACCOUNT" "$flag" "$path"
  # Status 2 means the question was never asked, which would let this
  # assertion pass on a host where the probe is broken.
  [ "$status" -eq 1 ] || {
    echo "expected a denial, got status ${status}: ${output}" >&2
    return 1
  }
}

make_series() {
  local name="$1"
  mkdir -p "${NF_NOVELS_DIR}/${name}/canon" "${NF_NOVELS_DIR}/${name}/1-book/manuscript"
  printf 'name: %s\n' "$name" > "${NF_NOVELS_DIR}/${name}/SERIES.yaml"
}

# ─── Series discovery ────────────────────────────────────────────────────────

@test "every SERIES.yaml under the novels root is discovered, nested book layout included" {
  make_series alpha
  make_series beta

  local found
  found="$(nf_watcher_discover_series "$NF_NOVELS_DIR" | sort)"
  local expected
  expected="$(printf '%s\n%s' "${NF_NOVELS_DIR}/alpha" "${NF_NOVELS_DIR}/beta")"

  [ "$found" = "$expected" ]
}

@test "discovery is empty, not an error, when the novels root has no series yet" {
  mkdir -p "$NF_NOVELS_DIR"
  [ -z "$(nf_watcher_discover_series "$NF_NOVELS_DIR")" ]
}

# ─── Task 2.16: write-area provisioning for a series created after install ──

@test "ensure_series_write_areas creates staging and received and grants write" {
  make_series alpha
  local series_dir="${NF_NOVELS_DIR}/alpha"

  nf_watcher_ensure_series_write_areas "$series_dir" "$NF_NORM_TEST_ACCOUNT"

  [ -d "${series_dir}/.forge/staging" ]
  [ -d "${series_dir}/.forge/received" ]
  sudo -n -u "$NF_NORM_TEST_ACCOUNT" bash -c "printf x > '${series_dir}/.forge/staging/probe.md'"
  [ -f "${series_dir}/.forge/staging/probe.md" ]
}

@test "a hand-created series the author adds after install is covered on the next sweep" {
  make_series newly-added
  nf_watcher_acl_sweep

  local series_dir="${NF_NOVELS_DIR}/newly-added"
  [ -d "${series_dir}/.forge/staging" ]
  sudo -n -u "$NF_NORM_TEST_ACCOUNT" bash -c "printf x > '${series_dir}/.forge/staging/probe.md'"
  [ -f "${series_dir}/.forge/staging/probe.md" ]
}

# ─── Tasks 2.20-2.21: moved-in content does not inherit, the normaliser fixes it ─

@test "a chapter moved directly into manuscript/ is not agent-readable until the normaliser runs" {
  make_series alpha
  local series_dir="${NF_NOVELS_DIR}/alpha"
  local manuscript="${series_dir}/1-book/manuscript"

  # The initial install-time grant (not exercised by this test directly) is
  # what the next line stands in for: the directory already carries the
  # account's default read ACL, exactly as it would after
  # nf_service_account_apply_acls ran at install.
  nf_acl_grant_tree_read "$manuscript" "$NF_NORM_TEST_ACCOUNT"

  # An ordinary novelist moving a chapter in from elsewhere, not creating it
  # with an editor pointed directly at manuscript/ — rename() relinks an
  # existing inode without re-evaluating the destination directory's default
  # ACL, so this file carries none of the grant a freshly created file would
  # have received automatically. Mode 600 rules out the plain "other" read
  # bit a default umask would otherwise grant on its own, isolating the
  # assertion below to what the ACL actually provides.
  printf 'chapter text' > "${NF_TEST_TMP}/chapter-03-elsewhere.md"
  chmod 600 "${NF_TEST_TMP}/chapter-03-elsewhere.md"
  mv "${NF_TEST_TMP}/chapter-03-elsewhere.md" "${manuscript}/chapter-03-arrival.md"

  account_cannot r "${manuscript}/chapter-03-arrival.md"

  nf_watcher_normalize_series "$series_dir" "$NF_NORM_TEST_ACCOUNT"

  account_can r "${manuscript}/chapter-03-arrival.md"
}

@test "the normaliser grants read-traverse on a moved-in file, never write" {
  make_series alpha
  local series_dir="${NF_NOVELS_DIR}/alpha"
  nf_acl_grant_tree_read "${series_dir}/canon" "$NF_NORM_TEST_ACCOUNT"
  printf 'secret lore' > "${NF_TEST_TMP}/moved-lore.md"
  chmod 600 "${NF_TEST_TMP}/moved-lore.md"
  mv "${NF_TEST_TMP}/moved-lore.md" "${series_dir}/canon/moved-lore.md"

  nf_watcher_normalize_series "$series_dir" "$NF_NORM_TEST_ACCOUNT"

  account_can r "${series_dir}/canon/moved-lore.md"
  account_cannot w "${series_dir}/canon/moved-lore.md"
}

@test "a file moved into staging is remediated for write, not only read" {
  make_series alpha
  local series_dir="${NF_NOVELS_DIR}/alpha"
  nf_watcher_ensure_series_write_areas "$series_dir" "$NF_NORM_TEST_ACCOUNT"

  # A write-then-rename pattern inside staging has the identical gap: the
  # renamed file's own inode never passed through staging's default ACL.
  printf 'draft' > "${NF_TEST_TMP}/draft.md"
  mv "${NF_TEST_TMP}/draft.md" "${series_dir}/.forge/staging/draft.md"

  account_cannot w "${series_dir}/.forge/staging/draft.md"

  nf_watcher_normalize_series "$series_dir" "$NF_NORM_TEST_ACCOUNT"

  account_can w "${series_dir}/.forge/staging/draft.md"
}

@test "a symlink an agent plants in staging is never followed by the normaliser's reapplication" {
  make_series alpha
  local series_dir="${NF_NOVELS_DIR}/alpha"
  nf_watcher_ensure_series_write_areas "$series_dir" "$NF_NORM_TEST_ACCOUNT"
  local outside="${NF_TEST_TMP}/outside-secret"
  mkdir -p "$outside"
  printf 'root-owned' > "${outside}/secret.txt"
  chmod 600 "${outside}/secret.txt"
  ln -s "${outside}/secret.txt" "${series_dir}/.forge/staging/escape"

  nf_watcher_normalize_series "$series_dir" "$NF_NORM_TEST_ACCOUNT"

  account_cannot r "${outside}/secret.txt"
  account_cannot w "${outside}/secret.txt"
}

# ─── The sweep covers every discovered series, not only the triggering job's ─

@test "the sweep normalises every discovered series regardless of which one triggered it" {
  make_series alpha
  make_series beta
  local alpha_canon="${NF_NOVELS_DIR}/alpha/canon"
  local beta_canon="${NF_NOVELS_DIR}/beta/canon"
  nf_acl_grant_tree_read "$alpha_canon" "$NF_NORM_TEST_ACCOUNT"
  nf_acl_grant_tree_read "$beta_canon" "$NF_NORM_TEST_ACCOUNT"
  printf 'a' > "${NF_TEST_TMP}/a.md" && chmod 600 "${NF_TEST_TMP}/a.md" && mv "${NF_TEST_TMP}/a.md" "${alpha_canon}/moved-a.md"
  printf 'b' > "${NF_TEST_TMP}/b.md" && chmod 600 "${NF_TEST_TMP}/b.md" && mv "${NF_TEST_TMP}/b.md" "${beta_canon}/moved-b.md"

  nf_watcher_acl_sweep

  account_can r "${alpha_canon}/moved-a.md"
  account_can r "${beta_canon}/moved-b.md"
}

@test "the sweep gracefully does nothing when the service account is not yet provisioned" {
  export NF_WATCHER_ACL_ACCOUNT="nf-does-not-exist-$$"
  make_series alpha

  run nf_watcher_acl_sweep
  [ "$status" -eq 0 ]
}

# ─── Trigger: immediately before every publish (Task 2.22) ──────────────────

@test "handle_drop normalises every discovered series before its own publish" {
  make_series alpha
  local manuscript="${NF_NOVELS_DIR}/alpha/1-book/manuscript"
  nf_acl_grant_tree_read "$manuscript" "$NF_NORM_TEST_ACCOUNT"
  printf 'moved chapter' > "${NF_TEST_TMP}/chapter-04.md"
  chmod 600 "${NF_TEST_TMP}/chapter-04.md"
  mv "${NF_TEST_TMP}/chapter-04.md" "${manuscript}/chapter-04-arrival.md"
  account_cannot r "${manuscript}/chapter-04-arrival.md"

  nf_drop_file "unrelated.md" "unrelated drop content"
  handle_drop "${NF_DROPZONE}/unrelated.md"

  account_can r "${manuscript}/chapter-04-arrival.md"
}

# ─── Trigger: bounded idle interval (Task 2.22) ──────────────────────────────

@test "the idle-interval trigger does not re-run before its interval elapses" {
  make_series alpha
  NF_WATCHER_ACL_LAST_RUN=$(date +%s)

  local manuscript="${NF_NOVELS_DIR}/alpha/1-book/manuscript"
  nf_acl_grant_tree_read "$manuscript" "$NF_NORM_TEST_ACCOUNT"
  printf 'moved' > "${NF_TEST_TMP}/c.md"
  chmod 600 "${NF_TEST_TMP}/c.md"
  mv "${NF_TEST_TMP}/c.md" "${manuscript}/chapter-05-arrival.md"

  nf_watcher_acl_sweep_if_due

  account_cannot r "${manuscript}/chapter-05-arrival.md"
}

@test "the idle-interval trigger runs once the interval has elapsed" {
  make_series alpha
  NF_WATCHER_ACL_LAST_RUN=0
  NF_WATCHER_ACL_INTERVAL=1

  local manuscript="${NF_NOVELS_DIR}/alpha/1-book/manuscript"
  nf_acl_grant_tree_read "$manuscript" "$NF_NORM_TEST_ACCOUNT"
  printf 'moved' > "${NF_TEST_TMP}/c.md" && chmod 600 "${NF_TEST_TMP}/c.md" && mv "${NF_TEST_TMP}/c.md" "${manuscript}/chapter-06-arrival.md"

  nf_watcher_acl_sweep_if_due

  account_can r "${manuscript}/chapter-06-arrival.md"
}
