#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  NF_FAKE_OPENCODE="${NF_TEST_TMP}/opencode"
  mkdir -p "$NF_NOVELS_DIR"
}

teardown() {
  nf_sandbox_teardown
}

write_opencode_stub() {
  local run_mode="$1"
  local auth_mode="${2:-v1-configured}"
  cat > "$NF_FAKE_OPENCODE" <<STUB
#!/usr/bin/env bash
if [[ "\$1" == auth ]]; then
  case "$auth_mode" in
    v1-configured)
      printf '%s\n' \
        '┌  Credentials ~/.local/share/opencode/auth.json' \
        '│' \
        '●  GitHub Copilot oauth' \
        '│' \
        '└  1 credentials'
      ;;
    v1-none)
      printf '%s\n' \
        '┌  Credentials ~/.local/share/opencode/auth.json' \
        '│' \
        '└  0 credentials'
      ;;
    v2-configured)
      printf '%s\n' 'GitHub Copilot  OAuth                       stored'
      ;;
    v2-none)
      printf '%s\n' 'No authenticated integrations'
      ;;
    unknown)
      echo 'credential store unavailable' >&2
      exit 1
      ;;
  esac
  exit 0
fi
if [[ "\$1" == models ]]; then
  printf '%s\n' 'opencode/subq-savant-1.4-free'
  if [[ "$auth_mode" == v1-* ]]; then
    printf '%s\n' 'github-copilot/claude-sonnet-4.5'
  elif [[ "$auth_mode" == v2-* ]]; then
    printf '%s\n' 'github-copilot/auto'
  fi
  exit 0
fi
if [[ "\$1" == run ]]; then
  printf '%s\n' "\$@" > "$NF_TEST_TMP/opencode.args"
  printf 'x' >> "$NF_TEST_TMP/opencode.runs"
  case "$run_mode" in
    success)
      printf '%s\n' '{"type":"text","part":{"text":"NOVEL_FORGE_REVIEW_RESULT {\"provider\":\"fixture-provider\",\"model\":\"fixture-model\",\"findings\":[{\"severity\":\"warning\"}]}"}}'
      ;;
    zero)
      printf '%s\n' '{"type":"text","part":{"text":"NOVEL_FORGE_REVIEW_RESULT {\"provider\":\"fixture-provider\",\"model\":\"fixture-model\",\"findings\":[]}"}}'
      ;;
    rejected)
      echo "authentication failed: invalid API key" >&2
      exit 1
      ;;
    unreachable)
      echo "network unreachable" >&2
      exit 1
      ;;
    json-rejected)
      printf '%s\n' '{"type":"error","error":{"type":"provider.auth","message":"authentication failed: invalid API key","status":401}}'
      exit 1
      ;;
  esac
fi
STUB
  chmod +x "$NF_FAKE_OPENCODE"
}

run_provider_state() {
  run env HOME="$HOME" NF_OPENCODE="$NF_FAKE_OPENCODE" \
    NF_TEST_SETUP="$NF_SETUP" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_review_provider_configured
    '
}

assert_provider_state() {
  local auth_mode="$1" expected="$2"
  write_opencode_stub success "$auth_mode"
  run_provider_state
  [ "$status" -eq "$expected" ]
}

@test "OpenCode 1.x auth vocabulary preserves configured, none, and unknown states and selects a credential-backed model" {
  assert_provider_state v1-configured 0
  assert_provider_state v1-none 1
  assert_provider_state unknown 2

  write_opencode_stub success v1-configured
  run_review_verification

  [ "$status" -eq 0 ]
  run grep -Fx -- '--model' "$NF_TEST_TMP/opencode.args"
  [ "$status" -eq 0 ]
  run grep -Fx -- 'github-copilot/claude-sonnet-4.5' "$NF_TEST_TMP/opencode.args"
  [ "$status" -eq 0 ]
}

@test "OpenCode 2.x auth vocabulary preserves configured, none, and unknown states and selects a credential-backed model" {
  assert_provider_state v2-configured 0
  assert_provider_state v2-none 1
  assert_provider_state unknown 2

  write_opencode_stub success v2-configured
  run_review_verification

  [ "$status" -eq 0 ]
  run grep -Fx -- '--model' "$NF_TEST_TMP/opencode.args"
  [ "$status" -eq 0 ]
  run grep -Fx -- 'github-copilot/auto' "$NF_TEST_TMP/opencode.args"
  [ "$status" -eq 0 ]
}

run_review_verification() {
  run env HOME="$HOME" NF_OPENCODE="$NF_FAKE_OPENCODE" \
    NF_TEST_SETUP="$NF_SETUP" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      NF_VERIFICATION_TIMEOUT=2
      nf_verify_review
    '
}

@test "review verification reports the model it invoked, not the one the answer claims to be" {
  write_opencode_stub success

  run_review_verification

  [ "$status" -eq 0 ]
  [[ "$output" == *"github-copilot/claude-sonnet-4.5"* ]]
  [[ "$output" != *"fixture-provider/fixture-model"* ]]
}

@test "a review that answers on the first attempt is not asked again" {
  write_opencode_stub success

  run_review_verification

  [ "$status" -eq 0 ]
  [ "$(wc -c < "${NF_TEST_TMP}/opencode.runs" | tr -d ' ')" -eq 1 ]
}

@test "review verification asks a second time before rejecting an empty review" {
  write_opencode_stub zero

  run_review_verification

  [ "$status" -ne 0 ]
  [[ "$output" == *"no findings"* ]]
  [ "$(wc -c < "${NF_TEST_TMP}/opencode.runs" | tr -d ' ')" -eq 2 ]
}

@test "review verification fails with provider setup guidance when no provider is configured" {
  cat > "$NF_FAKE_OPENCODE" <<'STUB'
#!/usr/bin/env bash
if [[ "$1" == auth ]]; then
  printf '%s\n' '└  0 credentials'
  exit 0
fi
echo "the model request failed" >&2
exit 1
STUB
  chmod +x "$NF_FAKE_OPENCODE"

  run_review_verification

  [ "$status" -ne 0 ]
  [[ "$output" == *"no usable model provider configured"* ]]
  [[ "$output" == *"opencode auth login"* ]]
}

@test "review verification reports a provider rejection as failure" {
  write_opencode_stub rejected

  run_review_verification

  [ "$status" -ne 0 ]
  [[ "$output" == *"authentication failed"* ]]
}

@test "review verification reports a JSONL provider rejection as failure" {
  write_opencode_stub json-rejected v2-configured

  run_review_verification

  [ "$status" -ne 0 ]
  [[ "$output" == *"authentication failed: invalid API key"* ]]
}

@test "review verification records an unreachable provider as unverified" {
  write_opencode_stub unreachable

  run_review_verification

  [ "$status" -eq 2 ]
  [[ "$output" == *"unverified"* ]]
}

@test "standalone verify action uses the shared install verification entry point" {
  run env HOME="$HOME" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set -- --verify
    source "$NF_TEST_SETUP" > /dev/null
    run_install_verification() { printf "standalone-verification\n"; }
    main
  '

  [ "$status" -eq 0 ]
  [ "$output" = standalone-verification ]
}
