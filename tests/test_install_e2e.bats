#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  NF_E2E_HARNESS="${NF_REPO_ROOT}/tests/fixtures/install-e2e/harness.bash"
  NF_FAKE_BIN="${NF_TEST_TMP}/bin"
  mkdir -p "$NF_FAKE_BIN"
  printf '%s\n' 'author-shell-setting=kept' > "${HOME}/.bashrc"
}

teardown() {
  nf_sandbox_teardown
}

run_setup_flow() {
  local platform="$1" review_mode="$2"
  shift 2

  run env HOME="$HOME" PATH="${NF_FAKE_BIN}:${PATH}" \
    NF_OPENCODE="${NF_FAKE_BIN}/opencode" \
    NF_E2E_BIN="$NF_FAKE_BIN" NF_E2E_PLATFORM="$platform" \
    NF_E2E_REVIEW_MODE="$review_mode" NF_TEST_SETUP="$NF_SETUP" \
    NF_TEST_HARNESS="$NF_E2E_HARNESS" bash -c '
      set -- "$@"
      source "$NF_TEST_SETUP"
      source "$NF_TEST_HARNESS"
      nf_e2e_prepare
      main
    ' _ "$@"
}

snapshot_install_state() {
  local destination="$1" file

  : > "$destination"
  # The marker records when the run happened, so two runs straddling a
  # second boundary differ there legitimately. Checksumming it whole made
  # this test pass only when both runs shared a wall-clock second. The
  # claim being made is that re-running changes no installed state, and a
  # timestamp recording that a run occurred is not installed state.
  printf '%s  install-marker\n' \
    "$(grep -v '^\(installed_at\|upgraded_at\)=' "$NF_INSTALL_MARKER" | sort | nf_sha256 /dev/stdin)" \
    >> "$destination"
  for file in \
    "${NF_NOVELS_DIR}/opencode.json" \
    "${HOME}/.config/novel-forge/env" \
    "${HOME}/.bashrc"; do
    printf '%s  %s\n' "$(nf_sha256 "$file")" "${file#"$HOME"/}" \
      >> "$destination"
  done
  while IFS= read -r file; do
    printf '%s  %s\n' "$(nf_sha256 "$file")" \
      "${file#"$NF_NOVELS_DIR"/}" >> "$destination"
  done < <(find "${NF_NOVELS_DIR}/.opencode/skills" -type f | sort)
}

@test "clean Linux install passes every selected health check and reviews the bundled fixture" {
  run_setup_flow linux success

  [ "$status" -eq 0 ]
  [[ "$output" == *"managed-services=verified"* ]]
  [[ "$output" == *"graphiti-memory=skipped"* ]]
  [[ "$output" == *"editorial-review=verified"* ]]
  [ "$(< "${HOME}/.e2e-review-fixture")" = "${NF_REPO_ROOT}/fixtures/review/chapter.md" ]
  [ -f "$NF_INSTALL_MARKER" ]
}

@test "forced macOS rendering path installs launchd agents that load only the secret store" {
  # This exercises the real macOS plist rendering path, not a running launchd session.
  rm -f "${HOME}/.bashrc"
  printf '%s\n' 'author-zsh-setting=kept' > "${HOME}/.zshrc"
  mkdir -p "${HOME}/.config/novel-forge"
  printf '%s\n' 'SERVICE_SECRET=mac-render-secret' > "${HOME}/.config/novel-forge/env"

  run_setup_flow macos success

  [ "$status" -eq 0 ]
  # enforce-canon-os-boundary Task 3.3: the managed OpenCode service is now
  # a LaunchDaemon written to the privileged system domain
  # (/Library/LaunchDaemons), administrator-gated exactly like real account
  # creation and ACL grants above, so install_opencode_launchd_daemon() is
  # stubbed here for the identical reason — this harness never touches the
  # test runner's actual host; services/com.novel-forge.opencode.plist's own
  # secret-loading rendering is proven for real in
  # tests/test_secrets.bats's "both launchd agents load secrets from the
  # protected store". The watcher stays a real per-user LaunchAgent this
  # harness renders and loads for real via its fake launchctl on PATH.
  local plist="${HOME}/Library/LaunchAgents/com.novel-forge.watcher.plist"
  grep -q "${HOME}/.config/novel-forge/env" "$plist"
  ! grep -q '.zshrc' "$plist"
  [ "$(< "${HOME}/.zshrc")" = 'author-zsh-setting=kept' ]
  local matches
  matches="$(grep -rl 'mac-render-secret' "$HOME")"
  [ "$matches" = "${HOME}/.config/novel-forge/env" ]
}

@test "retired workshop flag fails before installing any component" {
  run_setup_flow linux success --with-ai-writers-workshop

  [ "$status" -ne 0 ]
  [ ! -e "$NF_LEGACY_WRITERS_WORKSHOP_DIR" ]
  [[ "$output" == *"Unknown option: --with-ai-writers-workshop"* ]]
}

@test "full install fails without a provider, records no success, keeps its ownership proof" {
  run_setup_flow linux missing-provider

  [ "$status" -ne 0 ]
  [[ "$output" == *"no usable model provider configured"* ]]
  [[ "$output" == *"opencode auth login"* ]]
  [ -f "$NF_INSTALL_MARKER" ]
  [ -n "$(awk -F= '$1 == "owned_watcher_launcher_sha256" { print $2 }' \
      "$NF_INSTALL_MARKER")" ]
  [ -n "$(awk -F= '$1 == "owned_author_launcher_sha256" { print $2 }' \
      "$NF_INSTALL_MARKER")" ]
  [ -z "$(awk -F= '$1 == "framework_version" { print $2 }' "$NF_INSTALL_MARKER")" ]
  [ -z "$(awk -F= '$1 == "installed_at" { print $2 }' "$NF_INSTALL_MARKER")" ]
}

@test "running setup twice leaves checksummed state identical and creates no duplicate entries" {
  mkdir -p "${HOME}/.config/novel-forge"
  printf '%s\n' 'SERVICE_SECRET=idempotent-secret' > "${HOME}/.config/novel-forge/env"
  run_setup_flow linux success
  [ "$status" -eq 0 ]
  snapshot_install_state "${NF_TEST_TMP}/first.sha256"
  rm -f "${NF_NOVELS_DIR}/.novel-forge/templates/SERIES.yaml.tmpl"

  run_setup_flow linux success
  [ "$status" -eq 0 ]
  [ -f "${NF_NOVELS_DIR}/.novel-forge/templates/SERIES.yaml.tmpl" ]
  snapshot_install_state "${NF_TEST_TMP}/second.sha256"

  cmp -s "${NF_TEST_TMP}/first.sha256" "${NF_TEST_TMP}/second.sha256"
  [ -z "$(cut -d= -f1 "$NF_INSTALL_MARKER" | sort | uniq -d)" ]
  [ "$(grep -c '^export ' "${HOME}/.bashrc" || true)" -eq 0 ]
  [ "$(grep -c '"ai-writers-workshop"[[:space:]]*:' \
      "${NF_NOVELS_DIR}/opencode.json" || true)" -eq 0 ]
}

@test "forced legacy macOS rendering migration preserves active services and moves secrets before cleanup" {
  # This exercises ordered macOS migration and launchd rendering, not a live launchd session.
  rm -f "${HOME}/.bashrc"
  printf '%s\n' 'keep-before' '# Novel Forge API keys' \
    'export OPENAI_API_KEY="legacy-mac-secret"' 'keep-after' > "${HOME}/.zshrc"
  nf_fake_legacy_install
  printf '%s\n' '{"mcp":{}}' > "${NF_NOVELS_DIR}/opencode.json"
  mkdir -p "${HOME}/Library/LaunchAgents" "${HOME}/.e2e-launchd"
  printf '%s\n' 'legacy opencode plist' \
    > "${HOME}/Library/LaunchAgents/com.novel-forge.opencode.plist"
  printf '%s\n' 'legacy watcher plist' \
    > "${HOME}/Library/LaunchAgents/com.novel-forge.watcher.plist"
  touch "${HOME}/.e2e-launchd/com.novel-forge.opencode" \
    "${HOME}/.e2e-launchd/com.novel-forge.watcher"

  run_setup_flow macos success --upgrade

  [ "$status" -eq 0 ]
  [ "$(< "${HOME}/.zshrc")" = $'keep-before\nkeep-after' ]
  [ "$(< "${HOME}/.config/novel-forge/env")" = 'OPENAI_API_KEY=legacy-mac-secret' ]

  # The watcher is migrated for real: rewritten to source the protected
  # secret store, and unloaded/reloaded to pick that up.
  grep -q "${HOME}/.config/novel-forge/env" \
    "${HOME}/Library/LaunchAgents/com.novel-forge.watcher.plist"
  [ -e "${HOME}/.e2e-launchd/com.novel-forge.watcher" ]
  grep -q "unload .*com.novel-forge.watcher.plist" "${HOME}/.e2e-launchd.log"
  grep -q "load .*com.novel-forge.watcher.plist" "${HOME}/.e2e-launchd.log"

  # enforce-canon-os-boundary Task 3.3 replaced the opencode plist's
  # on-disk template entirely (per-user LaunchAgent -> system LaunchDaemon),
  # so nf_migrate_launchd_secret_loading() no longer has correct content to
  # write into this still-per-user path. Converting this install to the
  # system-level unit is Task Group 11's job and is implemented
  # (lib/migrations.sh's migrate_0_11_0_enforce_canon_os_boundary calls
  # nf_migrate_opencode_service_to_system_account), but this e2e harness
  # stubs that conversion step out exactly like it stubs account creation
  # and ACL granting above, so this assertion holds here because of the
  # stub, not because production still skips the conversion: the legacy
  # plist is left exactly as found, and — never unloaded, so never needing
  # a reload — its already-active marker from this test's own setup is
  # simply never disturbed.
  [ "$(< "${HOME}/Library/LaunchAgents/com.novel-forge.opencode.plist")" = 'legacy opencode plist' ]
  [ -e "${HOME}/.e2e-launchd/com.novel-forge.opencode" ]
  ! grep -q 'com.novel-forge.opencode.plist' "${HOME}/.e2e-launchd.log"
  [ "$(awk -F= '$1 == "framework_version" { print $2 }' "$NF_INSTALL_MARKER")" \
    = "$(awk -F'"' '/^NF_FRAMEWORK_VERSION=/ { print $2 }' "${NF_REPO_ROOT}/lib/version.sh")" ]
}

@test "uninstall removes every external framework artefact while preserving manuscripts canon and git history" {
  run_setup_flow linux success
  [ "$status" -eq 0 ]
  mkdir -p "${NF_NOVELS_DIR}/ember/canon" \
    "${NF_NOVELS_DIR}/ember/1-book/manuscript" \
    "${HOME}/.local/share/mcp-servers/graphiti" \
    "${HOME}/.local/share/mcp-servers/ai_writers_workshop"
  printf '%s\n' graphiti-token > \
    "${HOME}/.local/share/mcp-servers/graphiti/.novel-forge-owner"
  printf '%s\n' workshop-token > \
    "${HOME}/.local/share/mcp-servers/ai_writers_workshop/.novel-forge-owner"
  printf 'owned_graphiti_dir=%s\nowned_graphiti_token=graphiti-token\nowned_writers_workshop_dir=%s\nowned_writers_workshop_token=workshop-token\n' \
    "${HOME}/.local/share/mcp-servers/graphiti" \
    "${HOME}/.local/share/mcp-servers/ai_writers_workshop" >> "$NF_INSTALL_MARKER"
  printf '%s\n' 'canon survives' > "${NF_NOVELS_DIR}/ember/canon/characters.md"
  printf '%s\n' 'manuscript survives' \
    > "${NF_NOVELS_DIR}/ember/1-book/manuscript/chapter.md"
  git -C "$NF_NOVELS_DIR" add ember
  git -C "$NF_NOVELS_DIR" commit -m 'Add author work' > /dev/null
  local before_head before_history
  before_head="$(git -C "$NF_NOVELS_DIR" rev-parse HEAD)"
  before_history="$(git -C "$NF_NOVELS_DIR" log --format='%H %s')"
  touch "${HOME}/.e2e-falkordb"

  run_setup_flow linux success --uninstall

  [ "$status" -eq 0 ]
  [ -f "${NF_NOVELS_DIR}/ember/canon/characters.md" ]
  [ -f "${NF_NOVELS_DIR}/ember/1-book/manuscript/chapter.md" ]
  [ "$(git -C "$NF_NOVELS_DIR" rev-parse HEAD)" = "$before_head" ]
  [ "$(git -C "$NF_NOVELS_DIR" log --format='%H %s')" = "$before_history" ]
  [ ! -e "${HOME}/.config/systemd/user/novel-forge-watcher.service" ]
  [ ! -e "${HOME}/.config/systemd/user/novel-forge-opencode.service" ]
  [ ! -e "${HOME}/.local/bin/novel-forge-watcher" ]
  [ ! -e "${HOME}/.local/bin/novel-forge" ]
  [ ! -e "${HOME}/.local/bin/novel-forge-validator" ]
  [ ! -e "${HOME}/.local/share/mcp-servers/graphiti" ]
  [ ! -e "${HOME}/.local/share/mcp-servers/ai_writers_workshop" ]
  [ ! -e "${HOME}/.e2e-falkordb" ]
  [ ! -e "$NF_INSTALL_MARKER" ]
  [ -f "${HOME}/.config/novel-forge/env" ]
}
