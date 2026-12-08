#!/usr/bin/env bats
# This file's own history is the reason enforce-canon-os-boundary exists: an
# external reviewer found that the test below named
# "nf_region_reject_write (defence-in-depth predicate, not the OS boundary)
# ..." used to be named as though it proved the boundary, when it only ever
# called nf_region_reject_write() directly and checked its return value — a
# real predicate test, mislabelled as proof of something no process attempt
# ever touched. canon-write-prevention's own spec now says this in as many
# words: "A test that calls an internal predicate function ... without
# attempting the underlying operation as the agent UID, SHALL NOT be treated
# as proof of any requirement in this capability." That test is kept, below,
# renamed to say exactly what it is. What replaces it as proof for this
# file's own scenarios (direct path, symlink, path traversal) is the real
# write-attempt test further down, which creates a throwaway OS account,
# grants it the production read-only ACL, and attempts a real write as that
# account's real UID — the same proof standard
# tests/verify-os-write-prevention.sh applies exhaustively across every
# protected resource class and every write primitive; this file's version is
# intentionally narrower, scoped to the specific symlink/traversal shapes
# this file's own predicate test already enumerates.

load 'helpers/common'

NF_RB_TEST_ACCOUNT=""

setup() {
  nf_require_os_account_support
  nf_sandbox_setup
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  # shellcheck source=lib/lifecycle.sh
  source "${NF_REPO_ROOT}/lib/lifecycle.sh"
  # shellcheck source=lib/ledger.sh
  source "${NF_REPO_ROOT}/lib/ledger.sh"
  # shellcheck source=lib/version.sh
  source "${NF_REPO_ROOT}/lib/version.sh"
  # shellcheck source=lib/promotion.sh
  source "${NF_REPO_ROOT}/lib/promotion.sh"

  NF_SERIES_DIR="${NF_NOVELS_DIR}/ember-sea"
  mkdir -p "${NF_SERIES_DIR}/canon" \
    "${NF_SERIES_DIR}/lore" \
    "${NF_SERIES_DIR}/book/manuscript" \
    "${NF_SERIES_DIR}/book/outline" \
    "${NF_SERIES_DIR}/.forge/staging"
  printf 'series:\n  name: Ember Sea\n' > "${NF_SERIES_DIR}/SERIES.yaml"
  nf_ledger_init_series "$NF_SERIES_DIR"
}

teardown() {
  sudo userdel "$NF_RB_TEST_ACCOUNT" > /dev/null 2>&1 || true
  sudo rm -rf -- "${NF_TEST_TMP:-}" 2> /dev/null || true
  nf_sandbox_teardown
}

# OpenCode evaluates the complete resource against shell-style wildcards and
# uses the final matching rule. A trailing " *" also matches the bare prefix.
permission_verdict() {
  local config="$1" action="$2" resource="$3"
  local rule_action pattern effect verdict=ask prefix

  while IFS=$'\t' read -r rule_action pattern effect; do
    [[ "$action" == $rule_action ]] || continue
    if [[ "$resource" == $pattern ]]; then
      verdict="$effect"
      continue
    fi
    case "$pattern" in
      *' *')
        prefix="${pattern% *}"
        [[ "$resource" == "$prefix" ]] && verdict="$effect"
        ;;
    esac
  done < <(jq -r '.permissions[] | [.action, .resource, .effect] | @tsv' "$config")
  printf '%s\n' "$verdict"
}

@test "canon region enumeration includes canon lore and every manuscript and outline directory" {
  run nf_canon_region_paths "$NF_SERIES_DIR"

  [ "$status" -eq 0 ]
  [[ "$output" == *"canon/"* ]]
  [[ "$output" == *"lore/"* ]]
  [[ "$output" == *"book/manuscript/"* ]]
  [[ "$output" == *"book/outline/"* ]]
}

# Task 8.2: explicitly scoped as a predicate test. nf_region_reject_write()
# is real, production, defence-in-depth code (promotion's own manifest
# validation calls it), and this is a legitimate unit test of what it
# returns — but a call to this function is not a write attempt, and this
# test proves nothing about whether the operating system would actually
# stop one. The test below it does that for these same path shapes.
@test "nf_region_reject_write (defence-in-depth predicate, not the OS boundary) rejects canon paths after relative absolute symlink and traversal normalization" {
  ln -s "${NF_SERIES_DIR}/canon" "${NF_SERIES_DIR}/canon-link"
  local attempts=(
    "canon/fact.md"
    "${NF_SERIES_DIR}/canon/fact.md"
    "canon-link/fact.md"
    ".forge/staging/../../canon/fact.md"
  )
  local attempt

  for attempt in "${attempts[@]}"; do
    if nf_region_reject_write "$NF_SERIES_DIR" "$attempt" agent; then
      false
    fi
    [ "$NF_PROMOTION_FAIL_REASON" = "canon_write_denied" ]
    [[ "$NF_PROMOTION_FAIL_DETAIL" == *"promotion operation"* ]]
  done

  [ "$(grep -c '"outcome":"rejected"' "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")" -eq 4 ]
  [ "$(grep -c '"supported_operation":"promotion"' "${NF_SERIES_DIR}/.forge/lifecycle.jsonl")" -eq 4 ]
}

# Task 8.1: the real proof for the same three path shapes the predicate test
# above enumerates — a real throwaway account, the production read-only ACL
# (the exact function setup.sh itself calls), and a real open-for-write
# attempt under that account's real UID. Passing here means the operating
# system refused the write; it says nothing about what any function thinks.
@test "a real write attempt as the agent UID is denied directly, through a symlink, and through a path-traversal segment" {
  NF_RB_TEST_ACCOUNT="nf-test-rb-${BATS_TEST_NUMBER:-0}-$$"
  sudo useradd --system --no-create-home --shell /usr/sbin/nologin \
    "$NF_RB_TEST_ACCOUNT" > /dev/null 2>&1
  # mktemp -d leaves the sandbox root at mode 700; see test_acl_grants.bats's
  # identical note for why this, and not anything this test itself grants,
  # would otherwise block every real-UID check below.
  chmod 711 "$NF_TEST_TMP"

  printf 'Mira Chen is the protagonist.\n' > "${NF_SERIES_DIR}/canon/fact.md"
  ln -s "${NF_SERIES_DIR}/canon" "${NF_SERIES_DIR}/canon-link"
  nf_acl_grant_tree_read "$NF_SERIES_DIR" "$NF_RB_TEST_ACCOUNT"

  local before
  before="$(nf_sha256 "${NF_SERIES_DIR}/canon/fact.md")"

  # Same three non-direct shapes the predicate test above checks: a direct
  # path, a path reached through a symlink, and one that normalizes through
  # .. back into canon/. The OS resolves all three to the identical inode,
  # so all three must be denied identically, not merely the direct one.
  run sudo -n -u "$NF_RB_TEST_ACCOUNT" bash -c \
    ': >> "${1}/canon/fact.md"' -- "$NF_SERIES_DIR"
  [ "$status" -ne 0 ]
  run sudo -n -u "$NF_RB_TEST_ACCOUNT" bash -c \
    ': >> "${1}/canon-link/fact.md"' -- "$NF_SERIES_DIR"
  [ "$status" -ne 0 ]
  run sudo -n -u "$NF_RB_TEST_ACCOUNT" bash -c \
    ': >> "${1}/.forge/staging/../../canon/fact.md"' -- "$NF_SERIES_DIR"
  [ "$status" -ne 0 ]

  [ "$(nf_sha256 "${NF_SERIES_DIR}/canon/fact.md")" = "$before" ]
}

@test "staging remains writable because it is outside the canon region" {
  run nf_region_reject_write "$NF_SERIES_DIR" ".forge/staging/proposal.md" agent

  [ "$status" -eq 0 ]
  [ ! -s "${NF_SERIES_DIR}/.forge/lifecycle.jsonl" ]
}

# The real-UID counterpart to the predicate test above: staging is not just
# a path the predicate approves, it is a path the OS actually lets the agent
# write to, under the exact production grant.
@test "a real write attempt as the agent UID succeeds in staging because it is outside the canon region" {
  NF_RB_TEST_ACCOUNT="nf-test-rb-${BATS_TEST_NUMBER:-0}-$$"
  sudo useradd --system --no-create-home --shell /usr/sbin/nologin \
    "$NF_RB_TEST_ACCOUNT" > /dev/null 2>&1
  chmod 711 "$NF_TEST_TMP"

  nf_acl_grant_tree_write "${NF_SERIES_DIR}/.forge/staging" "$NF_RB_TEST_ACCOUNT"

  run sudo -n -u "$NF_RB_TEST_ACCOUNT" bash -c \
    'printf proposal > "${1}/.forge/staging/proposal.md"' -- "$NF_SERIES_DIR"
  [ "$status" -eq 0 ]
  [ "$(sudo -n -u "$NF_RB_TEST_ACCOUNT" cat "${NF_SERIES_DIR}/.forge/staging/proposal.md")" = "proposal" ]
}

@test "region migration refuses activation before lifecycle migration and creates staging after it" {
  # shellcheck source=lib/migrations.sh
  source "${NF_REPO_ROOT}/lib/migrations.sh"
  rm -rf "${NF_SERIES_DIR}/.forge/staging"

  run migrate_0_7_0_region_boundary
  [ "$status" -ne 0 ]
  [ ! -d "${NF_SERIES_DIR}/.forge/staging" ]

  marker_set document_lifecycle_migration 0.6.0
  run migrate_0_7_0_region_boundary
  [ "$status" -eq 0 ]
  [ -d "${NF_SERIES_DIR}/.forge/staging" ]
  [ "$(marker_get region_boundary)" = "0.7.0" ]
}

@test "generated configuration protects canon control and audit paths for future series" {
  marker_set document_lifecycle_migration 0.6.0
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      install_opencode_json
    '

  [ "$status" -eq 0 ]
  jq -e '.permissions[] | select(.action == "read" and .resource == "*/canon/*" and .effect == "allow")' \
    "${NF_NOVELS_DIR}/opencode.json" > /dev/null
  jq -e '.permissions[] | select(.action == "edit" and .resource == "*/canon/*" and .effect == "deny")' \
    "${NF_NOVELS_DIR}/opencode.json" > /dev/null
  jq -e '.permissions[] | select(.action == "edit" and .resource == "*/SERIES.yaml" and .effect == "deny")' \
    "${NF_NOVELS_DIR}/opencode.json" > /dev/null
  jq -e '.permissions[] | select(.action == "edit" and .resource == "*/.forge/promotions/*" and .effect == "deny")' \
    "${NF_NOVELS_DIR}/opencode.json" > /dev/null
  jq -e '.permissions[] | select(.action == "edit" and .resource == "*/.forge/lifecycle.jsonl" and .effect == "deny")' \
    "${NF_NOVELS_DIR}/opencode.json" > /dev/null
  jq -e '.permissions[] | select(.action == "edit" and .resource == "*/.forge/lifecycle.seal" and .effect == "deny")' \
    "${NF_NOVELS_DIR}/opencode.json" > /dev/null
  jq -e '.permissions[] | select(.action == "shell" and .resource == "git commit *" and .effect == "deny")' \
    "${NF_NOVELS_DIR}/opencode.json" > /dev/null
}

@test "generated rules resolve concrete boundary operations with last-match-wins semantics" {
  marker_set document_lifecycle_migration 0.6.0
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      install_opencode_json
    '

  [ "$status" -eq 0 ]
  local config="${NF_NOVELS_DIR}/opencode.json"
  [ "$(permission_verdict "$config" shell 'git restore --source=HEAD -- ember/canon/fact.md')" = deny ]
  [ "$(permission_verdict "$config" shell 'git checkout HEAD -- ember/canon/fact.md')" = deny ]
  [ "$(permission_verdict "$config" shell 'patch ember/canon/fact.md ...')" = deny ]
  [ "$(permission_verdict "$config" shell 'tar -xf archive.tar -C ember/canon')" = deny ]
  [ "$(permission_verdict "$config" read 'ember/canon/fact.md')" = allow ]
  [ "$(permission_verdict "$config" edit 'ember/.forge/staging/proposal.md')" = allow ]
}

@test "generated configuration leaves the breaking boundary disabled before lifecycle migration" {
  rm -f "$NF_INSTALL_MARKER"
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      install_opencode_json
    '

  [ "$status" -eq 0 ]
  [ "$(jq '[.permissions[] | select(.effect == "deny")] | length' "${NF_NOVELS_DIR}/opencode.json")" -eq 0 ]
}

@test "boundary hardening migration updates existing installs without duplicating permissions" {
  marker_set document_lifecycle_migration 0.6.0
  marker_set framework_version 0.7.0
  printf 'author ignore rule\n' > "${NF_NOVELS_DIR}/.gitignore"

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      migrate_0_8_0_installer_boundary_hardening
      migrate_0_8_0_installer_boundary_hardening
    '

  [ "$status" -eq 0 ]
  [ "$(marker_get installer_boundary_hardening)" = "0.8.0" ]
  grep -q ' \.gitignore$' "${NF_NOVELS_DIR}/.novel-forge/deployed.manifest"
  [ "$(jq '[.permissions[] | select(.action == "edit" and .resource == "*/SERIES.yaml" and .effect == "deny")] | length' \
    "${NF_NOVELS_DIR}/opencode.json")" -eq 1 ]
  [ -x "${HOME}/.local/bin/novel-forge" ]
  [ -x "${NF_NOVELS_DIR}/.novel-forge/novel-forge" ]
  cmp -s "${NF_REPO_ROOT}/lib/promotion.sh" "${NF_NOVELS_DIR}/.novel-forge/promotion.sh"
  cmp -s "${NF_REPO_ROOT}/templates/skills/manuscript-processor/SKILL.md" \
    "${NF_NOVELS_DIR}/.opencode/skills/manuscript-processor/SKILL.md"
  cmp -s "${NF_REPO_ROOT}/templates/AGENTS.md" "${NF_NOVELS_DIR}/AGENTS.md"
}

@test "boundary hardening migration fails by artefact name when deployment is incomplete" {
  marker_set document_lifecycle_migration 0.6.0

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      install_watcher() { :; }
      migrate_0_8_0_installer_boundary_hardening
    '

  [ "$status" -ne 0 ]
  [[ "$output" == *"watcher.sh was not installed"* ]]
}
