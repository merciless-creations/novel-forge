#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  export NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  mkdir -p "${NF_NOVELS_DIR}/series-one/.forge/staging"
  printf '%s\n' 'series:' '  name: "Series One"' > "${NF_NOVELS_DIR}/series-one/SERIES.yaml"

  env HOME="$HOME" NF_NOVELS_DIR="$NF_NOVELS_DIR" NF_SETUP="$NF_SETUP" bash -c "
    set --
    source \"\$NF_SETUP\" > /dev/null
    nf_resolve_paths
    install_watcher > /dev/null
  "

  source "${NF_REPO_ROOT}/lib/platform.sh"
  source "${NF_REPO_ROOT}/lib/findings.sh"
  NF_FINDING_RULE_ID="canon.name"
  NF_FINDING_SEVERITY="warning"
  NF_FINDING_TARGET_PATH="book/manuscript/chapter-01.md"
  NF_FINDING_LOCATION="line 12"
  NF_FINDING_OBSERVED_TEXT="Jon"
  NF_FINDING_PROPOSED_REPLACEMENT="John"
  NF_FINDING_CANON_SOURCE="canon/characters.md"
  nf_write_finding "${NF_NOVELS_DIR}/series-one/.forge/staging"
  TEST_FINDING_ID="$NF_FINDING_ID"
}

teardown() {
  nf_sandbox_teardown
}

@test "installed author command and watcher load their deployed dependencies" {
  run "${HOME}/.local/bin/novel-forge" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"findings"* ]]
  [[ "$output" == *"finding"* ]]
  [[ "$output" == *"promote"* ]]
  [[ "$output" == *"revert"* ]]

  run bash -c 'source "$1"' _ "${NF_NOVELS_DIR}/.novel-forge/watcher.sh"
  [ "$status" -eq 0 ]
}

@test "findings lists an open proposal through the installed command" {
  run "${HOME}/.local/bin/novel-forge" findings series-one

  [ "$status" -eq 0 ]
  [[ "$output" == *"${TEST_FINDING_ID}"* ]]
  [[ "$output" == *"book/manuscript/chapter-01.md"* ]]
}

@test "finding shows the selected proposal through the installed command" {
  run "${HOME}/.local/bin/novel-forge" finding series-one "$TEST_FINDING_ID"

  [ "$status" -eq 0 ]
  [[ "$output" == *"${TEST_FINDING_ID}"* ]]
  [[ "$output" == *"John"* ]]
  [[ "$output" == *"canon/characters.md"* ]]
}

@test "revert reports an unknown promotion as an author-actionable failure" {
  run "${HOME}/.local/bin/novel-forge" revert series-one missing-transaction

  [ "$status" -ne 0 ]
  [[ "$output" == *"missing-transaction"* ]]
  [[ "$output" == *"What to do:"* ]]
  [[ "$output" != *"BASH_SOURCE"* ]]
}
