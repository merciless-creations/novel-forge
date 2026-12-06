#!/usr/bin/env bats

load 'helpers/common'

setup() {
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

@test "direct canon writes are rejected after relative absolute symlink and traversal normalization" {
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

@test "staging remains writable because it is outside the canon region" {
  run nf_region_reject_write "$NF_SERIES_DIR" ".forge/staging/proposal.md" agent

  [ "$status" -eq 0 ]
  [ ! -s "${NF_SERIES_DIR}/.forge/lifecycle.jsonl" ]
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
