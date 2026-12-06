#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  set --
  source "${NF_REPO_ROOT}/pins.env"
}

teardown() {
  nf_sandbox_teardown
}

@test "source repository pins are immutable refs" {
  [[ "${NF_GRAPHITI_REF}" != "main" ]]
  [[ "${NF_GRAPHITI_REF}" != "master" ]]
  [[ "${NF_GRAPHITI_REF}" != "latest" ]]
  [[ "${NF_WRITERS_WORKSHOP_REF}" =~ ^[0-9a-f]{40}$ ]]
}

@test "container and package pins identify exact releases" {
  [[ "${NF_FALKORDB_IMAGE}" =~ :v[0-9]+[.][0-9]+[.][0-9]+$ ]]
  [[ "${NF_FALKORDB_IMAGE}" != *":latest" ]]
  [[ "${NF_MEM0_VERSION}" =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]]
  [[ "${NF_UV_VERSION}" =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]]
}

@test "installer fetch call sites contain no floating dependency refs" {
  run grep -E 'git clone|falkordb/falkordb:latest|astral[.]sh/uv/install[.]sh|get[.]docker[.]com' "${NF_SETUP}"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}
