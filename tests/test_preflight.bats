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

# The operating system is pinned rather than detected so each branch is
# asserted on every runner. Reading the host's value would leave whichever
# message the runner does not produce untested on both platforms.
preflight_without_package_manager() {
  run env HOME="${HOME}" NF_OPENCODE="${NF_FAKE_BIN}/opencode" \
    NF_TEST_SETUP="${NF_SETUP}" NF_TEST_OS="$1" bash -c '
      set --
      source "${NF_TEST_SETUP}"
      NF_OS="${NF_TEST_OS}"
      NF_PKG_MANAGER=unknown
      run_preflight_checks
    '
}

@test "missing package manager names supported installation methods on Linux" {
  preflight_without_package_manager linux

  [ "$status" -ne 0 ]
  [[ "$output" == *"Install apt, dnf, or pacman"* ]]
}

@test "missing package manager names Homebrew on macOS" {
  preflight_without_package_manager macos

  [ "$status" -ne 0 ]
  [[ "$output" == *"Install Homebrew"* ]]
}

@test "successful preflight reports detected versioned tools" {
  run_preflight_checks_in_sandbox

  [ "$status" -eq 0 ]
  [[ "$output" == *"Bash "*"(minimum 3.2.0)"* ]]
  [[ "$output" == *"OpenCode 1.19.3 (minimum 1.19.3)"* ]]
  [[ "$output" == *"git "*"(minimum 2.20.0)"* ]]
  [[ "$output" == *"Detected curl "* ]]
}

write_opencode_credentials_stub() {
  local summary="$1"
  {
    printf '%s\n' '#!/usr/bin/env bash'
    printf '%s\n' 'if [[ "${1:-}" == auth ]]; then'
    printf '  printf %s\n' "'%s\\n' '${summary}'"
    printf '%s\n' '  exit 0'
    printf '%s\n' 'fi'
    printf '%s\n' 'echo 1.19.3'
  } > "${NF_FAKE_BIN}/opencode"
  chmod +x "${NF_FAKE_BIN}/opencode"
}

@test "preflight refuses an OpenCode with no provider credentials" {
  write_opencode_credentials_stub '0 credentials'

  run_preflight_checks_in_sandbox

  [ "$status" -ne 0 ]
  [[ "$output" == *"no provider credentials"* ]]
  [[ "$output" == *"opencode auth login"* ]]
}

@test "preflight refusing a credential-less OpenCode changes nothing" {
  write_opencode_credentials_stub '0 credentials'
  local before after
  before="$(find "${HOME}" -mindepth 1 -print | sort)"

  run_preflight_checks_in_sandbox

  [ "$status" -ne 0 ]
  after="$(find "${HOME}" -mindepth 1 -print | sort)"
  [ "$after" = "$before" ]
}

@test "preflight accepts an OpenCode that reports a credential" {
  write_opencode_credentials_stub '2 credentials'

  run_preflight_checks_in_sandbox

  [[ "$output" == *"at least one provider credential"* ]]
  [[ "$output" != *"opencode auth login"* ]]
}

@test "preflight continues when the credential list cannot be read" {
  write_opencode_credentials_stub 'Credentials are elsewhere now'

  run_preflight_checks_in_sandbox

  [[ "$output" == *"Could not read OpenCode's credential list"* ]]
  [[ "$output" != *"opencode auth login"* ]]
}

@test "preflight refuses a newer OpenCode reporting no authenticated integrations" {
  write_opencode_credentials_stub 'No authenticated integrations'

  run_preflight_checks_in_sandbox

  [ "$status" -ne 0 ]
  [[ "$output" == *"no provider credentials"* ]]
  [[ "$output" == *"opencode auth login"* ]]
}
