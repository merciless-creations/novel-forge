#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  NF_SECRET_FILE="${HOME}/.config/novel-forge/env"
  NF_FAKE_BIN="${NF_TEST_TMP}/bin"
  mkdir -p "${HOME}/.opencode/bin" "${HOME}/.local/bin" "$NF_FAKE_BIN"
}

teardown() {
  nf_sandbox_teardown
}

plist_command() {
  awk '/<string>if \[\[ -f __HOME__/ {
    sub(/^[[:space:]]*<string>/, "")
    sub(/<\/string>[[:space:]]*$/, "")
    gsub(/__HOME__/, ENVIRON["HOME"])
    print
    exit
  }' "$1"
}

write_service_probe() {
  local path="$1"
  cat > "$path" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "${SERVICE_SECRET:-absent}" > "${HOME}/service-result"
STUB
  chmod +x "$path"
}

write_curl_stub() {
  cat > "${NF_FAKE_BIN}/curl" <<'STUB'
#!/usr/bin/env bash
output=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --output)
      output="$2"
      shift 2
      ;;
    *) shift ;;
  esac
done
case "${NF_CURL_MODE}" in
  verified)
    printf '{}\n' > "$output"
    printf '200'
    ;;
  rejected)
    printf '{"error":{"message":"invalid credential"}}\n' > "$output"
    printf '401'
    ;;
  unreachable)
    echo "connection refused" >&2
    exit 7
    ;;
esac
STUB
  chmod +x "${NF_FAKE_BIN}/curl"
}

@test "both launchd agents load secrets from the protected store" {
  write_service_probe "${HOME}/.opencode/bin/opencode"
  write_service_probe "${HOME}/.local/bin/novel-forge-watcher"
  mkdir -p "$(dirname "$NF_SECRET_FILE")"
  printf 'SERVICE_SECRET=loaded\n' > "$NF_SECRET_FILE"

  run bash -c "$(plist_command "${NF_REPO_ROOT}/services/com.novel-forge.opencode.plist")"
  [ "$status" -eq 0 ]
  [ "$(< "${HOME}/service-result")" = loaded ]
  rm "${HOME}/service-result"
  run bash -c "$(plist_command "${NF_REPO_ROOT}/services/com.novel-forge.watcher.plist")"

  [ "$status" -eq 0 ]
  [ "$(< "${HOME}/service-result")" = loaded ]
}

@test "both launchd agents start when the secret store is absent" {
  write_service_probe "${HOME}/.opencode/bin/opencode"
  write_service_probe "${HOME}/.local/bin/novel-forge-watcher"

  run bash -c "$(plist_command "${NF_REPO_ROOT}/services/com.novel-forge.opencode.plist")"
  [ "$status" -eq 0 ]
  [ "$(< "${HOME}/service-result")" = absent ]
  rm "${HOME}/service-result"
  run bash -c "$(plist_command "${NF_REPO_ROOT}/services/com.novel-forge.watcher.plist")"

  [ "$status" -eq 0 ]
  [ "$(< "${HOME}/service-result")" = absent ]
}

@test "both systemd units tolerate an absent shared secret store" {
  local unit
  for unit in novel-forge-opencode.service novel-forge-watcher.service; do
    run awk -F= '/^EnvironmentFile=/ { print $2 }' "${NF_REPO_ROOT}/services/${unit}"
    [ "$status" -eq 0 ]
    [ "$output" = '-%h/.config/novel-forge/env' ]
  done
}

@test "secret store creation and permission repair restrict both paths to the owner" {
  mkdir -p "$(dirname "$NF_SECRET_FILE")"
  printf 'OPENAI_API_KEY=fixture-secret\n' > "$NF_SECRET_FILE"
  chmod 755 "$(dirname "$NF_SECRET_FILE")"
  chmod 644 "$NF_SECRET_FILE"

  run env HOME="$HOME" NF_SECRET_FILE="$NF_SECRET_FILE" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    nf_secret_store_ensure
    printf "%s %s\n" "$(nf_file_mode "$(dirname "$NF_SECRET_FILE")")" "$(nf_file_mode "$NF_SECRET_FILE")"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"700 600"* ]]
  [[ "$output" == *"Restricted permissions"* ]]
}

@test "writing the same secret twice leaves one unchanged entry" {
  run env HOME="$HOME" NF_SECRET_FILE="$NF_SECRET_FILE" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    nf_secret_write OPENAI_API_KEY first-secret
    before="$(nf_sha256 "$NF_SECRET_FILE")"
    nf_secret_write OPENAI_API_KEY first-secret
    after="$(nf_sha256 "$NF_SECRET_FILE")"
    printf "%s %s %s\n" "$(grep -c "^OPENAI_API_KEY=" "$NF_SECRET_FILE")" "$before" "$after"
  '

  [ "$status" -eq 0 ]
  set -- $output
  [ "$1" -eq 1 ]
  [ "$2" = "$3" ]
}

@test "removing a secret disables its dependent generated component" {
  mkdir -p "$NF_NOVELS_DIR" "$(dirname "$NF_SECRET_FILE")"
  printf 'OPENAI_API_KEY=fixture-secret\n' > "$NF_SECRET_FILE"
  printf '{"mcp":{"graphiti-memory":{"enabled":true}}}\n' > "${NF_NOVELS_DIR}/opencode.json"

  run env HOME="$HOME" NF_SECRET_FILE="$NF_SECRET_FILE" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    nf_secret_remove OPENAI_API_KEY
  '

  [ "$status" -eq 0 ]
  ! awk -F= '$1 == "OPENAI_API_KEY" { found=1 } END { exit found ? 0 : 1 }' "$NF_SECRET_FILE"
  [ "$(jq -r '.mcp["graphiti-memory"].enabled' "${NF_NOVELS_DIR}/opencode.json")" = false ]
}

@test "a stored secret is reused non-interactively without prompting or revealing its value" {
  mkdir -p "$(dirname "$NF_SECRET_FILE")"
  printf 'OPENAI_API_KEY=fixture-secret-7890\n' > "$NF_SECRET_FILE"

  run env HOME="$HOME" NF_SECRET_FILE="$NF_SECRET_FILE" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    nf_secret_collect OPENAI_API_KEY "must not prompt" selected
    printf "%s\n" "$selected" > "$HOME/selected-secret"
  ' < /dev/null

  [ "$status" -eq 0 ]
  [[ "$output" == *"****7890"* ]]
  [[ "$output" != *"fixture-secret-7890"* ]]
  [ "$(< "$HOME/selected-secret")" = fixture-secret-7890 ]
}

@test "framework-owned shell exports migrate into the store and are removed without changing other lines" {
  printf 'keep-before\n# Novel Forge API keys\nexport OPENAI_API_KEY="legacy-secret"\nkeep-after\n' > "$HOME/.bashrc"

  run env HOME="$HOME" NF_SECRET_FILE="$NF_SECRET_FILE" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    NF_SHELL_CONFIG="$HOME/.bashrc"
    nf_import_shell_secrets
    nf_cleanup_shell_secrets
    printf "stored=%s\n" "$(nf_secret_get OPENAI_API_KEY)"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"stored=legacy-secret"* ]]
  [ "$(< "$HOME/.bashrc")" = $'keep-before\nkeep-after' ]
}

@test "an unowned shell export is reported without modifying the shell file" {
  printf 'export OPENAI_API_KEY="author-secret"\nkeep-me\n' > "$HOME/.bashrc"
  local before
  before="$(cksum "$HOME/.bashrc")"

  run env HOME="$HOME" NF_SECRET_FILE="$NF_SECRET_FILE" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    NF_SHELL_CONFIG="$HOME/.bashrc"
    nf_cleanup_shell_secrets
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"not positively identified"* ]]
  [ "$(cksum "$HOME/.bashrc")" = "$before" ]
}

@test "launchd migration rewrites existing agents before shell cleanup can run" {
  mkdir -p "${HOME}/Library/LaunchAgents"
  printf 'old opencode agent\n' > "${HOME}/Library/LaunchAgents/com.novel-forge.opencode.plist"
  printf 'old watcher agent\n' > "${HOME}/Library/LaunchAgents/com.novel-forge.watcher.plist"
  cat > "${NF_FAKE_BIN}/launchctl" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
  chmod +x "${NF_FAKE_BIN}/launchctl"

  run env HOME="$HOME" PATH="${NF_FAKE_BIN}:${PATH}" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    NF_SERVICE_MANAGER=launchd
    NF_SERVICE_DIR="$HOME/Library/LaunchAgents"
    nf_migrate_launchd_secret_loading
  '

  [ "$status" -eq 0 ]
  run awk '/\.config\/novel-forge\/env/ { found=1 } END { exit found ? 0 : 1 }' \
    "${HOME}/Library/LaunchAgents/com.novel-forge.opencode.plist" \
    "${HOME}/Library/LaunchAgents/com.novel-forge.watcher.plist"
  [ "$status" -eq 0 ]
}

@test "valid provider credentials are reported verified" {
  write_curl_stub

  run env HOME="$HOME" PATH="${NF_FAKE_BIN}:${PATH}" NF_CURL_MODE=verified \
    NF_TEST_SETUP="$NF_SETUP" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_validate_secret OPENAI_API_KEY fixture-secret
    '

  [ "$status" -eq 0 ]
  [[ "$output" == *"OPENAI_API_KEY verified"* ]]
}

@test "rejected provider credentials report the reason without revealing the secret" {
  write_curl_stub

  run env HOME="$HOME" PATH="${NF_FAKE_BIN}:${PATH}" NF_CURL_MODE=rejected \
    NF_TEST_SETUP="$NF_SETUP" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_validate_secret OPENAI_API_KEY fixture-secret
    '

  [ "$status" -eq 1 ]
  [[ "$output" == *"invalid credential"* ]]
  [[ "$output" != *"fixture-secret"* ]]
}

@test "an unreachable provider records stored credentials as unverified rather than rejected" {
  write_curl_stub

  run env HOME="$HOME" PATH="${NF_FAKE_BIN}:${PATH}" NF_CURL_MODE=unreachable \
    NF_TEST_SETUP="$NF_SETUP" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_validate_secret OPENAI_API_KEY fixture-secret
    '

  [ "$status" -eq 2 ]
  [[ "$output" == *"stored but unverified"* ]]
  [[ "$output" != *"rejected"* ]]
}

@test "configured secrets never enter the novels repository or shell configuration" {
  mkdir -p "$NF_NOVELS_DIR" "$(dirname "$NF_SECRET_FILE")"
  printf 'safe content\n' > "$NF_NOVELS_DIR/chapter.md"
  printf 'OPENAI_API_KEY=repository-scan-secret\n' > "$NF_SECRET_FILE"
  : > "$HOME/.bashrc"

  run env HOME="$HOME" NF_SECRET_FILE="$NF_SECRET_FILE" NF_TEST_SETUP="$NF_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    NF_SHELL_CONFIG="$HOME/.bashrc"
    NF_WITH_GRAPHITI=true
    NF_WITH_WRITERS_WORKSHOP=false
    nf_validate_secret() { return 0; }
    configure_api_keys
    install_opencode_json
    nf_cleanup_shell_secrets
  '

  [ "$status" -eq 0 ]
  run awk 'index($0, "repository-scan-secret") { found=1 } END { exit found ? 0 : 1 }' "$HOME/.bashrc"
  [ "$status" -ne 0 ]
  run awk 'index($0, "repository-scan-secret") { found=1 } END { exit found ? 0 : 1 }' "$NF_NOVELS_DIR"/*
  [ "$status" -ne 0 ]
}
