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
  cat > "$NF_FAKE_OPENCODE" <<STUB
#!/usr/bin/env bash
if [[ "\$1" == auth ]]; then
  printf '%s\n' '└  1 credentials'
  exit 0
fi
if [[ "\$1" == run ]]; then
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
  esac
fi
STUB
  chmod +x "$NF_FAKE_OPENCODE"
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

@test "review verification accepts a structured result with at least one finding and reports its provider model" {
  write_opencode_stub success

  run_review_verification

  [ "$status" -eq 0 ]
  [[ "$output" == *"fixture-provider/fixture-model"* ]]
}

@test "review verification rejects a structured result containing zero findings" {
  write_opencode_stub zero

  run_review_verification

  [ "$status" -ne 0 ]
  [[ "$output" == *"zero findings"* ]]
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
