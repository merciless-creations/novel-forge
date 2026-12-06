#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  NF_FAKE_BIN="${NF_TEST_TMP}/bin"
  mkdir -p "${NF_FAKE_BIN}"
  printf '%s\n' '#!/usr/bin/env bash' 'echo 1.19.3' > "${NF_FAKE_BIN}/opencode"
  chmod +x "${NF_FAKE_BIN}/opencode"
}

teardown() {
  nf_sandbox_teardown
}

run_preflight_checks_in_sandbox() {
  run env HOME="${HOME}" PATH="${NF_FAKE_BIN}:${PATH}" \
    NF_OPENCODE="${NF_FAKE_BIN}/opencode" NF_TEST_SETUP="${NF_SETUP}" bash -c '
      set --
      source "${NF_TEST_SETUP}"
      run_preflight_checks
    '
}

@test "failed preflight leaves the sandbox filesystem unchanged" {
  printf '%s\n' '#!/usr/bin/env bash' 'echo "git version 2.19.9"' > "${NF_FAKE_BIN}/git"
  chmod +x "${NF_FAKE_BIN}/git"
  local before after
  before="$(find "${HOME}" -mindepth 1 -print | sort)"

  run_preflight_checks_in_sandbox

  [ "$status" -ne 0 ]
  [[ "$output" == *"git 2.19.9 is below the required version"* ]]
  after="$(find "${HOME}" -mindepth 1 -print | sort)"
  [ "$after" = "$before" ]
}

@test "missing package manager names supported installation methods" {
  run env HOME="${HOME}" NF_OPENCODE="${NF_FAKE_BIN}/opencode" \
    NF_TEST_SETUP="${NF_SETUP}" bash -c '
      set --
      source "${NF_TEST_SETUP}"
      NF_PKG_MANAGER=unknown
      run_preflight_checks
    '

  [ "$status" -ne 0 ]
  [[ "$output" == *"Install apt, dnf, or pacman"* ]]
}

@test "successful preflight reports detected versioned tools" {
  run_preflight_checks_in_sandbox

  [ "$status" -eq 0 ]
  [[ "$output" == *"Bash "*"(minimum 3.2.0)"* ]]
  [[ "$output" == *"OpenCode 1.19.3 (minimum 1.19.3)"* ]]
  [[ "$output" == *"git "*"(minimum 2.20.0)"* ]]
  [[ "$output" == *"Detected curl "* ]]
}
