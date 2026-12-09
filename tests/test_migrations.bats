#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  nf_load_upgrade_libs
  # enforce-canon-os-boundary: migrate_0_11_0_enforce_canon_os_boundary calls
  # nf_service_account_ensure directly whenever setup.sh's own
  # nf_service_account_provision wrapper is not loaded, which is true for
  # every test in this file (nf_load_upgrade_libs sources only lib/*, never
  # setup.sh). Real account creation needs administrator privilege this
  # suite must never exercise against the host running it just to reach the
  # 0.10.0/0.11.0 tail of the migration chain; test_service_account.bats
  # already proves nf_service_account_ensure for real against throwaway
  # accounts, so every generic migration test here gets this lightweight
  # stub, and a test that wants to exercise migrate_0_11_0's own wiring
  # overrides it again locally.
  nf_service_account_ensure() { NF_SERVICE_ACCOUNT_RESULT=hardened; }
  # The same reasoning extends to migrate_0_13_0_service_account_home's
  # credential staging call: nf_migration_load_service_account_dependencies
  # only re-sources lib/service_account.sh when nf_service_account_ensure is
  # undefined, so the stub above (needed by every generic migration test
  # that runs the full chain through run_migrations/upgrade_install) also
  # hides nf_service_account_stage_opencode_credential from ever loading for
  # real. Stubbed here for the identical reason — no real sudo/file work
  # against this suite's sandboxed HOME — and overridden locally by the
  # 0.13.0 tests that exercise the real function.
  nf_service_account_stage_opencode_credential() { NF_SA_CREDENTIAL_STAGE_RESULT=absent; }
}

teardown() {
  # A handful of tests below exercise migrate_0_11_0's real constituent
  # setup.sh functions against a real throwaway account; they set these two
  # before doing anything risky so a failed assertion mid-test (which bats
  # aborts on immediately) still leaves nothing real-account-shaped behind.
  if [[ -n "${NF_TEST_SA_CLEANUP_NAME:-}" ]]; then
    sudo userdel "$NF_TEST_SA_CLEANUP_NAME" > /dev/null 2>&1 || true
    sudo groupdel "$NF_TEST_SA_CLEANUP_NAME" > /dev/null 2>&1 || true
    sudo groupdel "${NF_TEST_SA_CLEANUP_NAME}-status" > /dev/null 2>&1 || true
    case "${NF_TEST_SA_CLEANUP_HOME:-}" in
      /var/lib/nf-mig-*) sudo rm -rf -- "$NF_TEST_SA_CLEANUP_HOME" ;;
    esac
  fi
  nf_sandbox_teardown
}

nf_make_lifecycle_migration_series() {
  local series="${NF_NOVELS_DIR}/ember-sea"

  mkdir -p "${series}/1-ashes/manuscript" "${series}/canon" "${series}/lore"
  printf '%s\n' 'name: Ember Sea' > "${series}/SERIES.yaml"
  printf '%s\r\n' \
    '---' \
    'title: "The Salt Gate"' \
    'chapter: 1' \
    'story: "Ashes"' \
    'series: "Ember Sea"' \
    'part: 1' \
    'pov: "Mara"' \
    'word_count: 842' \
    '---' > "${series}/1-ashes/manuscript/chapter-01-salt-gate.md"
  printf '%s' 'The tide held its breath.' >> "${series}/1-ashes/manuscript/chapter-01-salt-gate.md"
  printf '%s\n' \
    '---' \
    'title: The Bell Tower' \
    'chapter: 2' \
    'story: Ashes' \
    'series: Ember Sea' \
    'part: 1' \
    'pov: Iven' \
    'word_count: 917' \
    'status: draft' \
    '---' \
    'The bell sounded once.' > "${series}/1-ashes/manuscript/chapter-02-bell-tower.md"
  printf '%s\n' \
    '---' \
    'title: Characters' \
    'story: Ashes' \
    'series: Ember Sea' \
    'part: canon' \
    'pov: none' \
    'word_count: 26' \
    '---' \
    '# Characters' > "${series}/canon/characters.md"
  printf '%s\n' '# Loose research notes' > "${series}/lore/notes.md"
  printf '%s\n' '---' 'title: [broken' '# Missing closing delimiter' \
    > "${series}/canon/broken.md"
}

nf_hash_without_status() {
  local source="$1"
  local stripped="${NF_TEST_TMP}/status-stripped-$2"

  python3 -c '
import pathlib, sys
source = pathlib.Path(sys.argv[1]).read_bytes()
lines = source.splitlines(keepends=True)
pathlib.Path(sys.argv[2]).write_bytes(b"".join(
    line for line in lines if not line.startswith(b"status:")
))
' "$source" "$stripped"
  nf_sha256 "$stripped"
}

nf_make_workshop_0_9_install() {
  local checkout="$NF_LEGACY_WRITERS_WORKSHOP_DIR"
  local skill=".opencode/skills/narrative-workshop/SKILL.md"

  mkdir -p "${NF_NOVELS_DIR}/.novel-forge" \
    "${NF_NOVELS_DIR}/.opencode/skills/narrative-workshop" "$checkout"
  printf '%s\n' 'old server-dependent instructions' > "${NF_NOVELS_DIR}/AGENTS.md"
  printf '%s\n' 'old server-dependent skill' > "${NF_NOVELS_DIR}/${skill}"
  printf '%s\n' 'author work survives' > "${NF_NOVELS_DIR}/author-notes.md"
  printf '%s\n' \
    '{"theme":"author-theme","mcp":{"ai-writers-workshop":{"enabled":true},"author-server":{"enabled":true}}}' \
    > "${NF_NOVELS_DIR}/opencode.json"
  nf_manifest_record "$NF_NOVELS_DIR" AGENTS.md \
    "$(nf_sha256 "${NF_NOVELS_DIR}/AGENTS.md")"
  nf_manifest_record "$NF_NOVELS_DIR" "$skill" \
    "$(nf_sha256 "${NF_NOVELS_DIR}/${skill}")"
  printf '%s\n' 'author customization' >> "${NF_NOVELS_DIR}/AGENTS.md"
  printf '%s\n' 'author customization' >> "${NF_NOVELS_DIR}/${skill}"
  printf '%s\n' workshop-token > "${checkout}/.novel-forge-owner"
  mkdir -p "$NF_CONFIG_DIR"
  printf 'framework_version=0.9.0\nwith_writers_workshop=true\npin_writers_workshop=legacy-pin\nowned_writers_workshop_dir=%s\nowned_writers_workshop_token=workshop-token\n' \
    "$checkout" > "$NF_INSTALL_MARKER"
}

nf_make_utf8_lifecycle_series() {
  local series="${NF_NOVELS_DIR}/utf8-series"
  local chapter="${series}/1-cafe/manuscript/chapter-01-resume.md"

  mkdir -p "$(dirname "$chapter")"
  printf '%s\n' 'name: UTF-8 Series' > "${series}/SERIES.yaml"
  printf '%s\n' \
    '---' \
    'title: "Café — Résumé"' \
    'author: "Ümlaut Ñoño"' \
    'status: draft' \
    'trailing: "日本語テキスト"' \
    '---' \
    '“Après the storm,” she said. 日本語の本文。' > "$chapter"
}

nf_backup_has_checksum() {
  local directory="$1"
  local expected="$2"
  local file

  while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    [[ "$(nf_sha256 "$file")" == "$expected" ]] && return 0
  done < <(find "$directory" -type f)
  return 1
}

@test "the legacy install fixture writes a parseable object config" {
  nf_fake_legacy_install

  run jq -c . "${NF_NOVELS_DIR}/opencode.json"

  [ "$status" -eq 0 ]
  [ "$output" = "{}" ]
}

@test "a legacy install upgrades to the current framework version" {
  nf_fake_legacy_install

  run upgrade_install "$(detect_install_state)"
  [ "$status" -eq 0 ]
  [ "$(marker_get framework_version)" = "${NF_FRAMEWORK_VERSION}" ]
  [ "$(marker_get adopted_from)" = "${NF_PRE_MARKER_VERSION}" ]
  [ "$(marker_get novels_dir)" = "${NF_NOVELS_DIR}" ]
}

@test "upgrading a legacy install makes it current" {
  nf_fake_legacy_install
  upgrade_install legacy
  [ "$(detect_install_state)" = "current" ]
}

@test "upgrade is idempotent" {
  nf_fake_legacy_install
  upgrade_install legacy

  run upgrade_install "$(detect_install_state)"
  [ "$status" -eq 0 ]
  [ "$(marker_get framework_version)" = "${NF_FRAMEWORK_VERSION}" ]
  [ "$(grep -c '^framework_version=' "${NF_INSTALL_MARKER}")" = "1" ]
}

@test "upgrade refuses to downgrade a newer install" {
  nf_fake_legacy_install
  marker_record_install "99.0.0"

  run upgrade_install "$(detect_install_state)"
  [ "$status" -ne 0 ]
  [[ "$output" == *"refusing to downgrade"* ]]
  [ "$(marker_get framework_version)" = "99.0.0" ]
}

@test "upgrade refuses an absent install" {
  run upgrade_install absent
  [ "$status" -ne 0 ]
  [[ "$output" == *"no upgradable installation"* ]]
}

@test "upgrade refuses a partial install" {
  nf_fake_partial_install

  run upgrade_install "$(detect_install_state)"
  [ "$status" -ne 0 ]
  [[ "$output" == *"incomplete"* ]]
}

@test "pending migrations are ordered and filtered by installed version" {
  NF_MIGRATIONS=(
    "0.2.0:migrate_a"
    "0.3.0:migrate_b"
    "0.4.0:migrate_c"
  )

  run pending_migrations 0.2.0
  [ "${lines[0]}" = "0.3.0:migrate_b" ]
  [ "${lines[1]}" = "0.4.0:migrate_c" ]
  [ "${#lines[@]}" -eq 2 ]

  run pending_migrations 0.4.0
  [ "$output" = "" ]
}

@test "a failing migration stops the ones after it" {
  migrate_first()  { marker_set first_ran yes; }
  migrate_broken() { return 1; }
  migrate_last()   { marker_set last_ran yes; }

  NF_MIGRATIONS=(
    "0.2.0:migrate_first"
    "0.3.0:migrate_broken"
    "0.4.0:migrate_last"
  )

  run run_migrations 0.1.0
  [ "$status" -ne 0 ]

  [ "$(marker_get first_ran)" = "yes" ]
  [ "$(marker_get failed_migration)" = "migrate_broken" ]

  run marker_get last_ran
  [ "$status" -ne 0 ]
}

@test "an interrupted upgrade resumes from the last completed step" {
  migrate_first()  { marker_set first_ran "${first_ran_count:-1}"; }
  migrate_broken() { [[ -f "${NF_TEST_TMP}/unblock" ]]; }
  migrate_last()   { marker_set last_ran yes; }

  NF_MIGRATIONS=(
    "0.2.0:migrate_first"
    "0.3.0:migrate_broken"
    "0.4.0:migrate_last"
  )

  run run_migrations 0.1.0
  [ "$status" -ne 0 ]
  [ "$(marker_get framework_version)" = "0.2.0" ]

  touch "${NF_TEST_TMP}/unblock"

  run run_migrations "$(marker_get framework_version)"
  [ "$status" -eq 0 ]
  [ "$(marker_get last_ran)" = "yes" ]
  [ "$(marker_get framework_version)" = "${NF_FRAMEWORK_VERSION}" ]
}

@test "an undefined migration is reported rather than skipped" {
  NF_MIGRATIONS=( "0.2.0:migrate_does_not_exist" )

  run run_migrations 0.1.0
  [ "$status" -ne 0 ]
  [[ "$output" == *"is not defined"* ]]
}

@test "a halted upgrade names what was applied and what was not" {
  migrate_first()  { return 0; }
  migrate_broken() { return 1; }
  migrate_last()   { return 0; }

  NF_MIGRATIONS=(
    "0.2.0:migrate_first"
    "0.3.0:migrate_broken"
    "0.4.0:migrate_last"
  )

  run run_migrations 0.1.0
  [ "$status" -ne 0 ]
  [[ "$output" == *"applied: migrate_first"* ]]
  [[ "$output" == *"not applied: migrate_broken migrate_last"* ]]
}

@test "a halt on the first migration reports nothing as applied" {
  migrate_broken() { return 1; }

  NF_MIGRATIONS=( "0.2.0:migrate_broken" )

  run run_migrations 0.1.0
  [ "$status" -ne 0 ]
  [[ "$output" == *"applied: none"* ]]
  [[ "$output" == *"not applied: migrate_broken"* ]]
}

@test "the inbox migration refuses to run without its dependencies" {
  nf_fake_legacy_install

  run bash -c '
    set -euo pipefail
    source "'"${NF_REPO_ROOT}"'/lib/version.sh"
    source "'"${NF_REPO_ROOT}"'/lib/migrations.sh"
    migrate_0_3_0_transactional_inbox
  '
  [ "$status" -ne 0 ]
  [[ "$output" == *"not loaded"* ]]
}

@test "an old inbox directory becomes a ready job" {
  nf_fake_legacy_install
  mkdir -p "${NF_NOVELS_DIR}/.inbox/book one/nested"
  echo "chapter" > "${NF_NOVELS_DIR}/.inbox/book one/chapter-01.docx"
  echo "notes" > "${NF_NOVELS_DIR}/.inbox/book one/nested/notes.md"

  upgrade_install legacy

  [ ! -e "${NF_NOVELS_DIR}/.inbox/book one" ]
  [ "$(nf_ready_jobs | wc -l)" -eq 1 ]

  local job
  job="$(nf_ready_jobs)"
  [ -f "${job}/content/chapter-01.docx" ]
  [ -f "${job}/content/nested/notes.md" ]
  [ "$(nf_manifest_field "${job}/manifest.json" outcome)" = "migrated" ]
  [ "$(nf_manifest_field "${job}/manifest.json" reason)" = "pre_transactional_inbox" ]
  [ "$(nf_manifest_field "${job}/manifest.json" source_filename)" = "book one" ]
}

@test "the inbox migration leaves the new layout alone" {
  nf_fake_legacy_install
  mkdir -p "${NF_NOVELS_DIR}/.inbox/ready/existing-job/content"
  echo "kept" > "${NF_NOVELS_DIR}/.inbox/ready/existing-job/content/kept.md"

  upgrade_install legacy

  [ -f "${NF_NOVELS_DIR}/.inbox/ready/existing-job/content/kept.md" ]
  [ "$(nf_ready_jobs | wc -l)" -eq 1 ]
  [ -d "${NF_NOVELS_DIR}/.inbox/tmp" ]
  [ -d "${NF_NOVELS_DIR}/.inbox/quarantine" ]
}

@test "the inbox migration carries hidden leftover directories" {
  nf_fake_legacy_install
  mkdir -p "${NF_NOVELS_DIR}/.inbox/.notes"
  echo "hidden" > "${NF_NOVELS_DIR}/.inbox/.notes/draft.md"

  upgrade_install legacy

  local job
  job="$(nf_ready_jobs)"
  [ -f "${job}/content/draft.md" ]
}

@test "re-running the inbox migration creates no second job" {
  nf_fake_legacy_install
  mkdir -p "${NF_NOVELS_DIR}/.inbox/book one"
  echo "chapter" > "${NF_NOVELS_DIR}/.inbox/book one/chapter-01.docx"

  upgrade_install legacy
  migrate_0_3_0_transactional_inbox

  [ "$(nf_ready_jobs | wc -l)" -eq 1 ]
}

@test "an interrupted inbox migration publishes its staged content on rerun" {
  nf_fake_legacy_install
  local legacy="${NF_NOVELS_DIR}/.inbox/book one"
  local fake_bin="${NF_TEST_TMP}/fake-bin"
  local blocked="${NF_TEST_TMP}/publish-blocked"
  local original_path="$PATH"
  local runner="${NF_TEST_TMP}/run-migration.sh"
  local deadline pid child staged
  mkdir -p "$legacy/nested" "$fake_bin"
  printf '%s\n' 'chapter survives' > "$legacy/chapter-01.docx"
  printf '%s\n' 'notes survive' > "$legacy/nested/notes.md"

  export NF_REAL_MV
  NF_REAL_MV="$(command -v mv)"
  export NF_TEST_READY_BLOCK="$blocked"
  cat > "${fake_bin}/mv" <<'STUB'
#!/usr/bin/env bash
destination=""
for argument in "$@"; do
  destination="$argument"
done
if [[ "$destination" == */.inbox/ready/* ]]; then
  printf '%s\n' "$$" > "$NF_TEST_READY_BLOCK"
  while kill -0 "$NF_TEST_MIGRATION_PID" 2> /dev/null; do :; done
  exit 143
fi
exec "$NF_REAL_MV" "$@"
STUB
  chmod +x "${fake_bin}/mv"

  cat > "$runner" <<RUNNER
#!/usr/bin/env bash
set -uo pipefail
export HOME="${HOME}"
export NF_NOVELS_DIR="${NF_NOVELS_DIR}"
export NF_DROPZONE="${NF_DROPZONE}"
export NF_TEST_READY_BLOCK="${blocked}"
export NF_REAL_MV="${NF_REAL_MV}"
export PATH="${fake_bin}:${PATH}"
export NF_TEST_MIGRATION_PID=\$\$
source "${NF_REPO_ROOT}/lib/platform.sh"
source "${NF_REPO_ROOT}/lib/notify.sh"
source "${NF_REPO_ROOT}/lib/intake.sh"
source "${NF_REPO_ROOT}/lib/version.sh"
source "${NF_REPO_ROOT}/lib/migrations.sh"
nf_resolve_paths
migrate_0_3_0_transactional_inbox
RUNNER
  chmod +x "$runner"

  "$runner" > "${NF_TEST_TMP}/migration.log" 2>&1 &
  pid=$!
  deadline=$(( $(date +%s) + 10 ))
  while kill -0 "$pid" 2> /dev/null && [[ ! -f "$blocked" ]] &&
        [[ $(date +%s) -lt $deadline ]]; do :; done
  [[ -f "$blocked" ]] || {
    kill -9 "$pid" 2> /dev/null || true
    wait "$pid" 2> /dev/null || true
    printf 'never observed staged publication; runner log:\n%s\n' \
      "$(cat "${NF_TEST_TMP}/migration.log")" >&2
    return 1
  }

  child="$(< "$blocked")"
  staged="$(find "${NF_NOVELS_DIR}/.inbox/tmp" -mindepth 2 -maxdepth 2 -type d -name content -print -quit)"
  [[ -n "$staged" ]]
  kill -9 "$pid" 2> /dev/null || true
  wait "$pid" 2> /dev/null || true
  deadline=$(( $(date +%s) + 10 ))
  while kill -0 "$child" 2> /dev/null && [[ $(date +%s) -lt $deadline ]]; do :; done
  if kill -0 "$child" 2> /dev/null; then
    kill -9 "$child" 2> /dev/null || true
    return 1
  fi

  PATH="$original_path"
  export PATH
  migrate_0_3_0_transactional_inbox

  [ ! -e "$legacy" ]
  [ "$(nf_ready_jobs | wc -l)" -eq 1 ]
  local job
  job="$(nf_ready_jobs)"
  [ "$(< "${job}/content/chapter-01.docx")" = "chapter survives" ]
  [ "$(< "${job}/content/nested/notes.md")" = "notes survive" ]
  [ "$(nf_manifest_field "${job}/manifest.json" source_filename)" = "book one" ]
  [ -z "$(find "${NF_NOVELS_DIR}/.inbox/tmp" -mindepth 1 -print -quit)" ]
}

@test "upgrading a four-skill install adds the three that were missing" {
  nf_fake_legacy_install
  [ "$(find "${NF_NOVELS_DIR}/.opencode/skills" -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq 4 ]

  upgrade_install legacy

  local expected
  expected="$(find "${NF_REPO_ROOT}/templates/skills" -mindepth 1 -maxdepth 1 -type d | wc -l)"
  [ "$(find "${NF_NOVELS_DIR}/.opencode/skills" -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq "$expected" ]
  [ -f "${NF_NOVELS_DIR}/.opencode/skills/story-memory/SKILL.md" ]
  [ -f "${NF_NOVELS_DIR}/.opencode/skills/narrative-workshop/SKILL.md" ]
  [ -f "${NF_NOVELS_DIR}/.opencode/skills/chapter-review/SKILL.md" ]
}

@test "upgrading preserves an instruction file the author edited" {
  nf_fake_legacy_install
  printf 'My own editorial rules.\n' > "${NF_NOVELS_DIR}/AGENTS.md"

  upgrade_install legacy

  run grep -rl 'My own editorial rules.' "${NF_NOVELS_DIR}/.novel-forge/backups"
  [ -n "$output" ]
  ! grep -q 'My own editorial rules.' "${NF_NOVELS_DIR}/AGENTS.md"
}

@test "the skill migration refuses to run without a payload directory" {
  nf_fake_legacy_install
  NF_PAYLOAD_DIR="${HOME}/nowhere"

  run migrate_0_4_0_deploy_every_skill
  [ "$status" -ne 0 ]
  [[ "$output" == *"no payload directory"* ]]
}

@test "the Mem0 migration backs up edited files and preserves an unowned binary" {
  local binary="${HOME}/.local/bin/mem0-mcp-server"
  local env_file="${HOME}/.config/novel-forge/env"
  local config="${NF_NOVELS_DIR}/opencode.json"
  local binary_before shell_before env_before config_before
  mkdir -p "$(dirname "$binary")" "$(dirname "$env_file")" "$NF_NOVELS_DIR"
  printf '%s\n' 'author-provided executable' > "$binary"
  printf '%s\n' 'export MEM0_API_KEY=secret' 'export KEEP=yes' > "$NF_SHELL_CONFIG"
  printf '%s\n' 'MEM0_API_KEY=secret' 'HOME_SETTING=kept' > "$env_file"
  printf '%s\n' '{"mcp":{"mem0":{"enabled":true},"author-server":{"enabled":true}}}' > "$config"
  binary_before="$(nf_sha256 "$binary")"
  shell_before="$(nf_sha256 "$NF_SHELL_CONFIG")"
  env_before="$(nf_sha256 "$env_file")"
  config_before="$(nf_sha256 "$config")"

  run migrate_0_5_0_remove_mem0

  [ "$status" -eq 0 ]
  [ "$(nf_sha256 "$binary")" = "$binary_before" ]
  grep -q '^export KEEP=yes$' "$NF_SHELL_CONFIG"
  ! grep -q MEM0_API_KEY "$NF_SHELL_CONFIG"
  grep -q '^HOME_SETTING=kept$' "$env_file"
  ! grep -q MEM0_API_KEY "$env_file"
  [ "$(jq -r '.mcp | has("mem0")' "$config")" = false ]
  [ "$(jq -r '.mcp | has("author-server")' "$config")" = true ]
  nf_backup_has_checksum "${NF_NOVELS_DIR}/.novel-forge/backups" "$shell_before"
  nf_backup_has_checksum "${NF_NOVELS_DIR}/.novel-forge/backups" "$env_before"
  nf_backup_has_checksum "${NF_NOVELS_DIR}/.novel-forge/backups" "$config_before"
  [ -e "${HOME}/.local/bin/mem0-mcp-server" ]
}

@test "the Mem0 migration reports invalid JSON with jq's parse error" {
  local config="${NF_NOVELS_DIR}/opencode.json"
  mkdir -p "$NF_NOVELS_DIR"
  printf '%s\n' '{' > "$config"

  run migrate_remove_mem0_config "$config" "$NF_NOVELS_DIR"

  [ "$status" -ne 0 ]
  [[ "$output" == *"is not valid JSON"* ]]
  [[ "$output" == *"parse error"* ]]
}

@test "the Mem0 migration names jq when the tool is unavailable" {
  local config="${NF_NOVELS_DIR}/opencode.json"
  mkdir -p "$NF_NOVELS_DIR"
  printf '%s\n' '{}' > "$config"

  PATH="" run migrate_remove_mem0_config "$config" "$NF_NOVELS_DIR"

  [ "$status" -ne 0 ]
  [[ "$output" == *"jq is unavailable"* ]]
  [[ "$output" != *"not valid JSON"* ]]
}

@test "the 0.10.0 upgrade deploys and records local replacements before withdrawal" {
  nf_make_workshop_0_9_install
  NF_FRAMEWORK_VERSION=0.10.0
  NF_MIGRATIONS=("0.10.0:migrate_0_10_0_remove_ai_writers_workshop")

  run run_migrations 0.9.0

  [ "$status" -eq 0 ]
  [[ "$output" == *"Deployed the local narrative reference"*"Removed the AI Writers Workshop MCP configuration entry"* ]]
  local relative
  for relative in \
    .opencode/references/narrative-patterns.md \
    .opencode/skills/narrative-workshop/SKILL.md \
    AGENTS.md; do
    [ "$(nf_manifest_lookup "$NF_NOVELS_DIR" "$relative")" = \
      "$(nf_sha256 "${NF_NOVELS_DIR}/${relative}")" ]
  done
  [ "$(jq -r '.theme' "${NF_NOVELS_DIR}/opencode.json")" = author-theme ]
  [ "$(jq -r '.mcp | has("author-server")' "${NF_NOVELS_DIR}/opencode.json")" = true ]
  [ "$(jq -r '.mcp | has("ai-writers-workshop")' "${NF_NOVELS_DIR}/opencode.json")" = false ]
  [ -f "${NF_NOVELS_DIR}/author-notes.md" ]
  [ ! -e "$NF_LEGACY_WRITERS_WORKSHOP_DIR" ]
  [ "$(marker_get framework_version)" = 0.10.0 ]
  ! marker_get with_writers_workshop > /dev/null
  ! marker_get pin_writers_workshop > /dev/null
  ! marker_get owned_writers_workshop_dir > /dev/null
  ! marker_get owned_writers_workshop_token > /dev/null
  grep -rl 'old server-dependent instructions' "${NF_NOVELS_DIR}/.novel-forge/backups" > /dev/null
  grep -rl 'old server-dependent skill' "${NF_NOVELS_DIR}/.novel-forge/backups" > /dev/null

  local installed_skill="${NF_NOVELS_DIR}/.opencode/skills/narrative-workshop/SKILL.md"
  local installed_reference="${NF_NOVELS_DIR}/.opencode/references/narrative-patterns.md"
  local section
  while IFS= read -r section; do
    grep -Fqx "## ${section}" "$installed_reference"
  done < <(awk -F'`' '/^Reference sections:$/ { listing=1; next }
                      listing && /^- `[^`]+`$/ { print $2; next }
                      listing { exit }' "$installed_skill")
}

@test "a replacement deployment failure preserves runtime state and rerun resumes" {
  nf_make_workshop_0_9_install
  local incomplete_payload="${NF_TEST_TMP}/incomplete-payload"
  cp -R "$NF_PAYLOAD_DIR" "$incomplete_payload"
  rm "${incomplete_payload}/skills/narrative-workshop/SKILL.md"
  NF_FRAMEWORK_VERSION=0.10.0
  NF_MIGRATIONS=("0.10.0:migrate_0_10_0_remove_ai_writers_workshop")
  NF_PAYLOAD_DIR="$incomplete_payload"

  run run_migrations 0.9.0

  [ "$status" -ne 0 ]
  [ "$(marker_get framework_version)" = 0.9.0 ]
  [ "$(jq -r '.mcp | has("ai-writers-workshop")' "${NF_NOVELS_DIR}/opencode.json")" = true ]
  [ -d "$NF_LEGACY_WRITERS_WORKSHOP_DIR" ]
  [ "$(marker_get with_writers_workshop)" = true ]

  NF_PAYLOAD_DIR="${NF_REPO_ROOT}/templates"
  run run_migrations 0.9.0

  [ "$status" -eq 0 ]
  [ "$(marker_get framework_version)" = 0.10.0 ]
  [ ! -e "$NF_LEGACY_WRITERS_WORKSHOP_DIR" ]
}

@test "a withdrawal failure keeps the deployed replacement resumable without advancing version" {
  nf_make_workshop_0_9_install
  printf '%s\n' '{' > "${NF_NOVELS_DIR}/opencode.json"
  NF_FRAMEWORK_VERSION=0.10.0
  NF_MIGRATIONS=("0.10.0:migrate_0_10_0_remove_ai_writers_workshop")

  run run_migrations 0.9.0

  [ "$status" -ne 0 ]
  [ "$(marker_get framework_version)" = 0.9.0 ]
  [ -d "$NF_LEGACY_WRITERS_WORKSHOP_DIR" ]
  [ "$(marker_get with_writers_workshop)" = true ]
  [ "$(nf_manifest_lookup "$NF_NOVELS_DIR" .opencode/references/narrative-patterns.md)" = \
    "$(nf_sha256 "${NF_NOVELS_DIR}/.opencode/references/narrative-patterns.md")" ]
  cmp -s "${NF_PAYLOAD_DIR}/skills/narrative-workshop/SKILL.md" \
    "${NF_NOVELS_DIR}/.opencode/skills/narrative-workshop/SKILL.md"
  cmp -s "${NF_PAYLOAD_DIR}/AGENTS.md" "${NF_NOVELS_DIR}/AGENTS.md"

  printf '%s\n' \
    '{"theme":"author-theme","mcp":{"ai-writers-workshop":{"enabled":true},"author-server":{"enabled":true}}}' \
    > "${NF_NOVELS_DIR}/opencode.json"
  run run_migrations 0.9.0

  [ "$status" -eq 0 ]
  [ "$(marker_get framework_version)" = 0.10.0 ]
  [ "$(jq -r '.mcp | has("author-server")' "${NF_NOVELS_DIR}/opencode.json")" = true ]
  [ ! -e "$NF_LEGACY_WRITERS_WORKSHOP_DIR" ]
}

@test "the lifecycle migration assigns states and records migration ledger entries" {
  nf_make_lifecycle_migration_series

  run migrate_0_6_0_document_lifecycle
  [ "$status" -eq 0 ]

  local series="${NF_NOVELS_DIR}/ember-sea"
  grep -q $'^status: accepted\r$' "${series}/1-ashes/manuscript/chapter-01-salt-gate.md"
  grep -q '^status: imported$' "${series}/1-ashes/manuscript/chapter-02-bell-tower.md"
  grep -q '^status: accepted$' "${series}/canon/characters.md"
  [ "$(grep -c '"actor":"migration"' "${series}/.forge/lifecycle.jsonl")" -eq 3 ]
  [[ "$output" == *"accepted=2 imported=1 skipped=2"* ]]
  [[ "$output" == *"draft -> imported: 1-ashes/manuscript/chapter-02-bell-tower.md"* ]]
}

@test "the lifecycle migration preserves every byte except the status line" {
  nf_make_lifecycle_migration_series
  local first="${NF_NOVELS_DIR}/ember-sea/1-ashes/manuscript/chapter-01-salt-gate.md"
  local second="${NF_NOVELS_DIR}/ember-sea/1-ashes/manuscript/chapter-02-bell-tower.md"
  local first_before second_before
  first_before="$(nf_hash_without_status "$first" first-before)"
  second_before="$(nf_hash_without_status "$second" second-before)"

  migrate_0_6_0_document_lifecycle

  [ "$(nf_hash_without_status "$first" first-after)" = "$first_before" ]
  [ "$(nf_hash_without_status "$second" second-after)" = "$second_before" ]
}

@test "the lifecycle migration uses byte offsets around UTF-8 status lines" {
  nf_make_utf8_lifecycle_series
  local chapter="${NF_NOVELS_DIR}/utf8-series/1-cafe/manuscript/chapter-01-resume.md"
  local before_without_status before
  before_without_status="$(nf_hash_without_status "$chapter" utf8-before)"
  before="$(nf_sha256 "$chapter")"
  [ "$(grep -c '^status:' "$chapter")" -eq 1 ]

  migrate_0_6_0_document_lifecycle

  [ "$(grep -c '^status:' "$chapter")" -eq 1 ]
  grep -q '^status: imported$' "$chapter"
  [ "$(nf_hash_without_status "$chapter" utf8-after)" = "$before_without_status" ]
  [ "$(nf_sha256 "$chapter")" != "$before" ]
}

@test "a failed lifecycle rename leaves the original chapter byte-identical" {
  nf_make_utf8_lifecycle_series
  local chapter="${NF_NOVELS_DIR}/utf8-series/1-cafe/manuscript/chapter-01-resume.md"
  local before
  before="$(nf_sha256 "$chapter")"
  nf_migration_parse_front_matter "$chapter"
  mv() {
    if [[ "$1" == "${chapter}.lifecycle."* && "$2" == "$chapter" ]]; then
      return 1
    fi
    command mv "$@"
  }

  run nf_migration_write_status "$chapter" imported

  [ "$status" -ne 0 ]
  [ "$(nf_sha256 "$chapter")" = "$before" ]
  [ -f "${chapter}.lifecycle.$$" ]
}

@test "the lifecycle migration reports and skips files without parseable front matter" {
  nf_make_lifecycle_migration_series
  local notes="${NF_NOVELS_DIR}/ember-sea/lore/notes.md"
  local broken="${NF_NOVELS_DIR}/ember-sea/canon/broken.md"
  local notes_before broken_before
  notes_before="$(nf_sha256 "$notes")"
  broken_before="$(nf_sha256 "$broken")"

  run migrate_0_6_0_document_lifecycle
  [ "$status" -eq 0 ]

  [ "$(nf_sha256 "$notes")" = "$notes_before" ]
  [ "$(nf_sha256 "$broken")" = "$broken_before" ]
  [[ "$output" == *"skipped (no YAML front matter): lore/notes.md"* ]]
  [[ "$output" == *"skipped (unparseable YAML front matter): canon/broken.md"* ]]
}

@test "the lifecycle migration is idempotent" {
  nf_make_lifecycle_migration_series
  local series="${NF_NOVELS_DIR}/ember-sea"
  local chapter="${series}/1-ashes/manuscript/chapter-01-salt-gate.md"
  local chapter_after_first ledger_after_first

  migrate_0_6_0_document_lifecycle
  chapter_after_first="$(nf_sha256 "$chapter")"
  ledger_after_first="$(nf_sha256 "${series}/.forge/lifecycle.jsonl")"

  run migrate_0_6_0_document_lifecycle
  [ "$status" -eq 0 ]
  [ "$(nf_sha256 "$chapter")" = "$chapter_after_first" ]
  [ "$(nf_sha256 "${series}/.forge/lifecycle.jsonl")" = "$ledger_after_first" ]
  [[ "$output" == *"accepted=0 imported=0 skipped=2"* ]]
}

@test "the region boundary gate requires lifecycle migration completion" {
  run nf_region_boundary_enable_allowed
  [ "$status" -ne 0 ]
  [[ "$output" == *"document lifecycle migration has not completed"* ]]

  nf_make_lifecycle_migration_series
  migrate_0_6_0_document_lifecycle

  run nf_region_boundary_enable_allowed
  [ "$status" -eq 0 ]
  [ "$(marker_get document_lifecycle_migration)" = "0.6.0" ]
}

@test "the seal migration adopts an unsealed ledger and reports what it sealed" {
  nf_make_lifecycle_migration_series
  local series="${NF_NOVELS_DIR}/ember-sea"
  migrate_0_6_0_document_lifecycle
  rm -f "${series}/.forge/lifecycle.seal"

  run migrate_0_9_0_seal_existing_ledgers
  [ "$status" -eq 0 ]
  [ -f "${series}/.forge/lifecycle.seal" ]
  [[ "$output" == *"sealed existing lifecycle history: ember-sea"* ]]
  [[ "$output" == *"adopted=1 already-sealed=0"* ]]
  [[ "$output" == *"cannot prove that history was never edited"* ]]
  [ "$(marker_get lifecycle_seal_migration)" = "0.9.0" ]
}

@test "an adopted ledger is readable again and the seal migration is idempotent" {
  nf_make_lifecycle_migration_series
  local series="${NF_NOVELS_DIR}/ember-sea"
  migrate_0_6_0_document_lifecycle
  rm -f "${series}/.forge/lifecycle.seal"

  run nf_ledger_verify_integrity "$series"
  [ "$status" -ne 0 ]

  migrate_0_9_0_seal_existing_ledgers
  nf_ledger_verify_integrity "$series"
  local seal_after_first
  seal_after_first="$(nf_sha256 "${series}/.forge/lifecycle.seal")"

  run migrate_0_9_0_seal_existing_ledgers
  [ "$status" -eq 0 ]
  [[ "$output" == *"adopted=0 already-sealed=1"* ]]
  [ "$(nf_sha256 "${series}/.forge/lifecycle.seal")" = "$seal_after_first" ]
}

@test "the seal migration leaves a series that never had a ledger alone" {
  nf_make_lifecycle_migration_series
  local series="${NF_NOVELS_DIR}/ember-sea"
  rm -rf "${series}/.forge"

  run migrate_0_9_0_seal_existing_ledgers
  [ "$status" -eq 0 ]
  [[ "$output" == *"adopted=0 already-sealed=0"* ]]
  [ ! -e "${series}/.forge/lifecycle.seal" ]
}

# ─── 0.11.0: enforce-canon-os-boundary (Tasks 11.1, 11.9-11.16) ────────────

@test "the 0.11.0 migration is registered after 0.10.0 in the real migration list" {
  local versions=() entry i position_0_10_0=-1
  for entry in "${NF_MIGRATIONS[@]}"; do
    versions+=("${entry%%:*}")
  done
  for ((i = 0; i < ${#versions[@]}; i++)); do
    [[ "${versions[$i]}" == "0.10.0" ]] && position_0_10_0=$i
  done
  [ "$position_0_10_0" -ge 0 ]
  [ "${versions[$((position_0_10_0 + 1))]}" = "0.11.0" ]

  run pending_migrations 0.10.0
  [ "$status" -eq 0 ]
  [ "$(head -n 1 <<< "$output")" = "0.11.0:migrate_0_11_0_enforce_canon_os_boundary" ]
}

@test "the 0.11.0 migration provisions the account, deploys the watcher, captures metadata, grants ACLs, then converts the service, in that order" {
  local log="${NF_TEST_TMP}/step-order.log"
  nf_service_account_ensure() { printf 'account\n' >> "$log"; NF_SERVICE_ACCOUNT_RESULT=created; }
  install_watcher() { printf 'watcher\n' >> "$log"; }
  nf_capture_fresh_install_metadata_baseline() { printf 'baseline\n' >> "$log"; }
  nf_service_account_apply_acls() { printf 'acls\n' >> "$log"; }
  nf_migrate_opencode_service_to_system_account() { printf 'service\n' >> "$log"; }

  run migrate_0_11_0_enforce_canon_os_boundary

  [ "$status" -eq 0 ]
  [ "$(< "$log")" = "$(printf 'account\nwatcher\nbaseline\nacls\nservice')" ]
  [ "$(marker_get enforce_canon_os_boundary_migration)" = "0.11.0" ]
}

@test "the 0.11.0 migration fails closed when the service account cannot be provisioned, recording no completion" {
  nf_service_account_ensure() {
    NF_SA_FAIL_REASON=missing_privilege
    NF_SA_FAIL_DETAIL="no administrator privilege is available"
    return 1
  }

  run migrate_0_11_0_enforce_canon_os_boundary

  [ "$status" -ne 0 ]
  [[ "$output" == *"no administrator privilege is available"* ]]
  run marker_get enforce_canon_os_boundary_migration
  [ "$status" -ne 0 ]
}

@test "the 0.11.0 migration fails closed when ACL application fails, recording no completion" {
  nf_service_account_ensure() { NF_SERVICE_ACCOUNT_RESULT=created; }
  nf_capture_fresh_install_metadata_baseline() { :; }
  nf_service_account_apply_acls() { return 1; }

  run migrate_0_11_0_enforce_canon_os_boundary

  [ "$status" -ne 0 ]
  run marker_get enforce_canon_os_boundary_migration
  [ "$status" -ne 0 ]
}

@test "an interrupted metadata baseline capture resumes without re-capturing or duplicating entries" {
  mkdir -p "${NF_NOVELS_DIR}/series-a/canon"
  printf 'name: Series A\n' > "${NF_NOVELS_DIR}/series-a/SERIES.yaml"
  printf '# Characters\n' > "${NF_NOVELS_DIR}/series-a/canon/characters.md"

  set --
  source "${NF_REPO_ROOT}/setup.sh" > /dev/null

  # Simulates an interruption after the novels-tree half of the capture
  # finished but before nf_capture_fresh_install_metadata_baseline recorded
  # overall completion: the baseline file exists, but the
  # metadata_baseline_captured marker that function sets at the very end
  # does not.
  nf_metadata_capture_tree "$NF_METADATA_BASELINE_FILE" "$NF_NOVELS_DIR"
  run marker_get metadata_baseline_captured
  [ "$status" -ne 0 ]

  run nf_capture_fresh_install_metadata_baseline
  [ "$status" -eq 0 ]
  [[ "$output" == *"Resuming an interrupted metadata baseline capture"* ]]
  [ "$(marker_get metadata_baseline_captured)" = true ]

  local path
  for path in "${NF_NOVELS_DIR}" "${NF_NOVELS_DIR}/series-a/SERIES.yaml" \
    "${NF_NOVELS_DIR}/series-a/canon/characters.md"; do
    [ "$(grep -cF "\"path\":\"${path}\"," "$NF_METADATA_BASELINE_FILE")" -eq 1 ]
  done
}

@test "re-running metadata baseline capture once already complete does not rescan" {
  mkdir -p "${NF_NOVELS_DIR}/series-a"
  printf 'name: Series A\n' > "${NF_NOVELS_DIR}/series-a/SERIES.yaml"

  set --
  source "${NF_REPO_ROOT}/setup.sh" > /dev/null

  run nf_capture_fresh_install_metadata_baseline
  [ "$status" -eq 0 ]
  local captured_once
  captured_once="$(cat "$NF_METADATA_BASELINE_FILE")"

  run nf_capture_fresh_install_metadata_baseline
  [ "$status" -eq 0 ]
  [[ "$output" == *"not recapturing"* ]]
  [ "$(cat "$NF_METADATA_BASELINE_FILE")" = "$captured_once" ]
}

# The remaining tests exercise migrate_0_11_0's real constituent functions
# (nf_service_account_ensure, nf_capture_fresh_install_metadata_baseline,
# nf_service_account_apply_acls) against a real throwaway account —
# test_service_account.bats's own pattern, reused here because Tasks
# 11.13-11.16 ask what the *migration* guarantees, not what the already
# individually-tested primitives guarantee in isolation.
nf_migration_test_account_setup() {
  # A real throwaway account traverses through every granted ancestor up to
  # and including $HOME, but $HOME's own parent here is the sandbox's
  # mktemp root, which defaults to mode 700 and sits outside that grant
  # chain entirely; tests/test_acl_grants.bats already carries this exact
  # fix for the identical reason. macOS additionally needs an access-list
  # entry on that chain, which the helper applies.
  nf_test_open_ancestors "$NF_TEST_TMP"
  chmod 711 "$NF_TEST_TMP"
  NF_MIGRATION_TEST_ID="nf-mig-$$"
  export NF_TEST_SA_CLEANUP_NAME="$NF_MIGRATION_TEST_ID"
  export NF_SERVICE_ACCOUNT_NAME="$NF_MIGRATION_TEST_ID"
  export NF_SERVICE_ACCOUNT_GROUP="$NF_MIGRATION_TEST_ID"
  export NF_SERVICE_STATUS_GROUP="${NF_MIGRATION_TEST_ID}-status"
  unset NF_SERVICE_ACCOUNT_HOME
  export NF_OPENCODE="${HOME}/.opencode/bin/opencode"
  mkdir -p "$(dirname "$NF_OPENCODE")"
  printf '#!/bin/sh\n' > "$NF_OPENCODE"
  chmod +x "$NF_OPENCODE"
  export NF_HEALTH_STATUS_DIR="${NF_TEST_TMP}/health-status"

  set --
  source "${NF_REPO_ROOT}/setup.sh" > /dev/null
  export NF_SERVICE_ACCOUNT_HOME
  export NF_TEST_SA_CLEANUP_HOME="$NF_SERVICE_ACCOUNT_HOME"
  # Real conversion to a system-level unit is out of scope for this file's
  # tests (it needs a real systemd/launchd session) and is proven narrowly
  # elsewhere; every test below is about the account/metadata/ACL steps.
  nf_migrate_opencode_service_to_system_account() { :; }
}

@test "migration captures metadata before granting ACLs, preserves content exactly, and converges on rerun" {
  nf_require_os_account_support
  nf_migration_test_account_setup
  local series="${NF_NOVELS_DIR}/series-a"
  mkdir -p "${series}/canon"
  printf 'name: Series A\n' > "${series}/SERIES.yaml"
  printf '# Characters\n' > "${series}/canon/characters.md"
  chmod 640 "${series}/canon/characters.md"
  local content_before
  content_before="$(nf_sha256 "${series}/canon/characters.md")"

  run migrate_0_11_0_enforce_canon_os_boundary
  [ "$status" -eq 0 ]

  # Task 11.2-11.8/11.9: the baseline recorded the file's pre-grant mode and
  # ACL, proving capture ran before the grant that follows changed
  # anything. Mode alone is not discriminating enough here (a read-only
  # grant's ACL mask can coincidentally leave `stat`'s reported mode
  # unchanged), so the ACL text itself is checked too: a baseline captured
  # after the grant would already carry the service account's own entry.
  local line
  line="$(grep -F "\"path\":\"${series}/canon/characters.md\"," "$NF_METADATA_BASELINE_FILE")"
  [ -n "$line" ]
  [ "$(nf_metadata_json_value "$line" mode)" = "640" ]
  [[ "$(nf_metadata_json_value "$line" acl)" != *"$NF_MIGRATION_TEST_ID"* ]]

  # Task 11.9: the grant is real.
  sudo -n -u "$NF_MIGRATION_TEST_ID" cat "${series}/canon/characters.md" > /dev/null

  # Task 11.16: content is byte-identical.
  [ "$(nf_sha256 "${series}/canon/characters.md")" = "$content_before" ]

  # Task 11.15: re-running reports success and changes nothing further.
  run migrate_0_11_0_enforce_canon_os_boundary
  [ "$status" -eq 0 ]
  [ "$(nf_sha256 "${series}/canon/characters.md")" = "$content_before" ]
  [ "$(marker_get enforce_canon_os_boundary_migration)" = "0.11.0" ]
  sudo -n -u "$NF_MIGRATION_TEST_ID" cat "${series}/canon/characters.md" > /dev/null
}

@test "an ACL grant interrupted partway through converges to full coverage on retry without touching the metadata record" {
  nf_require_os_account_support
  nf_migration_test_account_setup
  nf_service_account_ensure
  mkdir -p "${NF_NOVELS_DIR}/series-a/canon" "${NF_NOVELS_DIR}/series-b/canon"
  printf 'name: Series A\n' > "${NF_NOVELS_DIR}/series-a/SERIES.yaml"
  printf 'name: Series B\n' > "${NF_NOVELS_DIR}/series-b/SERIES.yaml"

  nf_capture_fresh_install_metadata_baseline
  local entries_before
  entries_before="$(grep -c '^.' "$NF_METADATA_BASELINE_FILE")"

  # Simulates an interruption during the per-series staging/received sweep:
  # series-b never receives its write grant because the sweep aborts before
  # reaching it.
  local real_sweep
  real_sweep="$(declare -f nf_create_series_staging)"
  nf_create_series_staging() {
    mkdir -p "${NF_NOVELS_DIR}/series-a/.forge/staging" "${NF_NOVELS_DIR}/series-a/.forge/received"
    nf_acl_grant_tree_write "${NF_NOVELS_DIR}/series-a/.forge/staging" "$NF_SERVICE_ACCOUNT_NAME"
    nf_acl_grant_tree_write "${NF_NOVELS_DIR}/series-a/.forge/received" "$NF_SERVICE_ACCOUNT_NAME"
    return 1
  }
  run nf_service_account_apply_acls
  [ "$status" -ne 0 ]
  run nf_acl_account_can "$NF_MIGRATION_TEST_ID" w "${NF_NOVELS_DIR}/series-b/.forge/staging/probe"
  [ "$status" -eq 1 ]

  eval "$real_sweep"
  run nf_service_account_apply_acls
  [ "$status" -eq 0 ]

  touch "${NF_NOVELS_DIR}/series-a/.forge/staging/probe" "${NF_NOVELS_DIR}/series-b/.forge/staging/probe"
  nf_acl_account_can "$NF_MIGRATION_TEST_ID" w "${NF_NOVELS_DIR}/series-a/.forge/staging/probe"
  nf_acl_account_can "$NF_MIGRATION_TEST_ID" w "${NF_NOVELS_DIR}/series-b/.forge/staging/probe"

  # Task 11.14: the metadata record captured before either apply_acls call
  # is neither lost nor duplicated by the ACL step itself.
  [ "$(grep -c '^.' "$NF_METADATA_BASELINE_FILE")" = "$entries_before" ]
}

# enforce-canon-os-boundary Task 5.3: the post-migration process-ownership
# audit. The topology is only as good as the installed unit files, so this
# renders them through the real installers and inspects the result rather
# than reading the templates: a template can be correct while a substitution
# that names the account leaks into the watcher unit, and only the rendered
# set shows that.
nf_install_units_for_audit() {
  set --
  # shellcheck source=setup.sh
  source "${NF_REPO_ROOT}/setup.sh"

  NF_SERVICE_MANAGER=systemd
  NF_SERVICE_DIR="${NF_TEST_TMP}/user-units"
  NF_OPENCODE_SERVICE_DIR="${NF_TEST_TMP}/system-units"
  NF_SERVICE_ACCOUNT_NAME="novel-forge-agent"
  NF_HEALTH_LOG_FILE="${NF_TEST_TMP}/health.log"
  NF_OPENCODE="${HOME}/.opencode/bin/opencode"
  SCRIPT_DIR="$NF_REPO_ROOT"
  mkdir -p "$NF_SERVICE_DIR" "$NF_OPENCODE_SERVICE_DIR" "$(dirname "$NF_OPENCODE")"
  cat > "$NF_OPENCODE" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  --help) echo "  opencode web                 start opencode server and open web interface" ;;
esac
STUB
  chmod +x "$NF_OPENCODE"

  systemctl() { :; }
  nf_sa_priv() { "$@"; }
  chown() { :; }

  install_systemd_services > /dev/null
}

@test "after migration exactly one installed unit runs as the service account" {
  nf_install_units_for_audit

  local unit naming=""
  for unit in "${NF_TEST_TMP}"/user-units/* "${NF_TEST_TMP}"/system-units/*; do
    [ -f "$unit" ] || continue
    if grep -qE '^(User|Group)=novel-forge-agent' "$unit"; then
      naming="${naming}$(basename "$unit") "
    fi
  done

  [ "$naming" = "novel-forge-opencode.service " ]
}

@test "the watcher unit installed beside it names no service account at all" {
  nf_install_units_for_audit

  local watcher="${NF_TEST_TMP}/user-units/novel-forge-watcher.service"
  [ -f "$watcher" ]
  run grep -c 'novel-forge-agent' "$watcher"
  [ "$output" = "0" ]
  run grep -cE '^User=' "$watcher"
  [ "$output" = "0" ]
}

@test "no unsubstituted service account placeholder survives installation" {
  nf_install_units_for_audit

  run grep -rl '__SERVICE_ACCOUNT__' "${NF_TEST_TMP}/user-units" "${NF_TEST_TMP}/system-units"
  [ "$status" -ne 0 ]
}

# The bug this install renders around (confirmed in a live container): HOME=
# pointed at the author's home, OpenCode chmod'd its own state file there,
# chmod requires ownership an ACL write grant cannot substitute for, and the
# service crash-looped forever. This proves the rendered unit never regresses
# back to the author's HOME, which an "unknown-placeholder" grep alone cannot
# catch (both __HOME__ and __AGENT_HOME__ substitute to *some* absolute path).
@test "the rendered systemd unit sets HOME to the agent's own home, not the author's" {
  nf_install_units_for_audit

  local unit="${NF_TEST_TMP}/system-units/novel-forge-opencode.service"
  [ -f "$unit" ]
  grep -qxF "Environment=HOME=${NF_SERVICE_ACCOUNT_HOME}" "$unit"
  run grep -c "Environment=HOME=${HOME}$" "$unit"
  [ "$output" = "0" ]
  run grep -rl '__AGENT_HOME__' "${NF_TEST_TMP}/user-units" "${NF_TEST_TMP}/system-units"
  [ "$status" -ne 0 ]
}

@test "the ACL tooling guard refuses on Linux when setfacl is absent" {
  NF_OS=linux
  mkdir -p "${NF_TEST_TMP}/empty-bin"
  run env PATH="${NF_TEST_TMP}/empty-bin" "$BASH" -c \
    "NF_OS=linux; $(declare -f nf_migration_acl_tooling_present); nf_migration_acl_tooling_present"

  [ "$status" -ne 0 ]
  [[ "$output" == *"install the 'acl' package"* ]]
}

@test "the ACL tooling guard asks nothing of macOS, where chmod +a is built in" {
  mkdir -p "${NF_TEST_TMP}/empty-bin-2"
  run env PATH="${NF_TEST_TMP}/empty-bin-2" "$BASH" -c \
    "NF_OS=macos; $(declare -f nf_migration_acl_tooling_present); nf_migration_acl_tooling_present"

  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the 0.11.0 migration refuses before provisioning when setfacl is missing" {
  local provisioned="${NF_TEST_TMP}/provisioned"
  NF_OS=linux
  nf_service_account_ensure() { touch "$provisioned"; NF_SERVICE_ACCOUNT_RESULT=created; }
  mkdir -p "${NF_TEST_TMP}/empty-bin"
  local saved="$PATH"
  PATH="${NF_TEST_TMP}/empty-bin"

  run migrate_0_11_0_enforce_canon_os_boundary
  PATH="$saved"

  [ "$status" -ne 0 ]
  [[ "$output" == *"install the 'acl' package"* ]]
  [ ! -e "$provisioned" ]
  run marker_get enforce_canon_os_boundary_migration
  [ "$status" -ne 0 ]
}

# ─── 0.10.0 completion token ────────────────────────────────────────────────

@test "the 0.10.0 migration records a completion token matching its siblings" {
  nf_make_workshop_0_9_install
  NF_FRAMEWORK_VERSION=0.10.0
  NF_MIGRATIONS=("0.10.0:migrate_0_10_0_remove_ai_writers_workshop")

  run run_migrations 0.9.0

  [ "$status" -eq 0 ]
  [ "$(marker_get remove_ai_writers_workshop_migration)" = "0.10.0" ]
}

# ─── 0.12.0: opencode serve-command detection reaches an existing install ──

nf_write_fake_opencode_help() {
  local path="$1"
  local body="$2"

  mkdir -p "$(dirname "$path")"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'cat <<'"'"'HELP'"'"'\n'
    printf '%s\n' "$body"
    printf 'HELP\n'
  } > "$path"
  chmod +x "$path"
}

@test "the 0.12.0 migration is registered after 0.11.0 in the real migration list" {
  local versions=() entry i position_0_11_0=-1
  for entry in "${NF_MIGRATIONS[@]}"; do
    versions+=("${entry%%:*}")
  done
  for ((i = 0; i < ${#versions[@]}; i++)); do
    [[ "${versions[$i]}" == "0.11.0" ]] && position_0_11_0=$i
  done
  [ "$position_0_11_0" -ge 0 ]
  [ "${versions[$((position_0_11_0 + 1))]}" = "0.12.0" ]

  run pending_migrations 0.11.0
  [ "$status" -eq 0 ]
  [ "$(head -n 1 <<< "$output")" = "0.12.0:migrate_0_12_0_service_command" ]
}

@test "the 0.12.0 migration re-renders the systemd unit with the detected serve command and redeploys every skill" {
  nf_write_fake_opencode_help "${NF_TEST_TMP}/opencode" \
'Commands:
  opencode acp                 start ACP server
  opencode service             manage background services
  opencode serve               Start the v2 API and web server'
  NF_OPENCODE="${NF_TEST_TMP}/opencode"
  NF_SERVICE_MANAGER=systemd
  NF_OPENCODE_SERVICE_DIR="${NF_TEST_TMP}/system-services"
  mkdir -p "$NF_OPENCODE_SERVICE_DIR" "$NF_NOVELS_DIR"
  : > "${NF_OPENCODE_SERVICE_DIR}/novel-forge-opencode.service"

  install_opencode_systemd_service() { : > "${NF_TEST_TMP}/rendered"; }
  nf_sa_priv() { "$@"; }
  nf_verify_opencode_service_systemd() { :; }
  systemctl() { :; }

  run migrate_0_12_0_service_command

  [ "$status" -eq 0 ]
  [[ "$output" == *"detected OpenCode subcommand 'serve'"* ]]
  [ -f "${NF_TEST_TMP}/rendered" ]
  [ "$(marker_get service_command_migration)" = "0.12.0" ]
  local name
  for name in continuity-checker prose-auditor world-bible manuscript-processor \
    narrative-workshop story-memory chapter-review; do
    [ -f "${NF_NOVELS_DIR}/.opencode/skills/${name}/SKILL.md" ]
  done
}

@test "the 0.12.0 migration refuses when OpenCode offers neither web nor serve, recording no completion" {
  nf_write_fake_opencode_help "${NF_TEST_TMP}/opencode" \
'Commands:
  opencode acp                 start ACP server
  opencode mcp                 manage MCP servers'
  NF_OPENCODE="${NF_TEST_TMP}/opencode"

  run migrate_0_12_0_service_command

  [ "$status" -ne 0 ]
  [[ "$output" == *"neither 'web' nor 'serve'"* ]]
  run marker_get service_command_migration
  [ "$status" -ne 0 ]
}

# ─── 0.13.0: fix the never-successfully-started managed service ───────────

@test "the 0.13.0 migration is registered after 0.12.0 in the real migration list" {
  local versions=() entry
  for entry in "${NF_MIGRATIONS[@]}"; do
    versions+=("${entry%%:*}")
  done
  local last=$((${#versions[@]} - 1))
  [ "${versions[$last]}" = "0.13.0" ]
  [ "${versions[$((last - 1))]}" = "0.12.0" ]

  run pending_migrations 0.12.0
  [ "$status" -eq 0 ]
  [ "$output" = "0.13.0:migrate_0_13_0_service_account_home" ]
}

@test "the 0.13.0 migration stages the credential before re-rendering and restarting the systemd unit" {
  local log="${NF_TEST_TMP}/step-order.log"
  NF_SERVICE_MANAGER=systemd
  NF_OPENCODE_SERVICE_DIR="${NF_TEST_TMP}/system-services"
  mkdir -p "$NF_OPENCODE_SERVICE_DIR"
  : > "${NF_OPENCODE_SERVICE_DIR}/novel-forge-opencode.service"

  nf_service_account_stage_opencode_credential() { printf 'credential\n' >> "$log"; }
  install_opencode_systemd_service() { printf 'render\n' >> "$log"; }
  nf_sa_priv() { printf 'nf_sa_priv %s\n' "$*" >> "$log"; }
  nf_verify_opencode_service_systemd() { printf 'verify\n' >> "$log"; }

  run migrate_0_13_0_service_account_home

  [ "$status" -eq 0 ]
  [ "$(< "$log")" = "$(printf 'credential\nrender\nnf_sa_priv systemctl restart novel-forge-opencode.service\nverify')" ]
  [ "$(marker_get service_account_home_migration)" = "0.13.0" ]
}

@test "the 0.13.0 migration refuses when the credential cannot be staged, recording no completion" {
  nf_service_account_stage_opencode_credential() {
    NF_SA_FAIL_REASON=credential_stage_failed
    NF_SA_FAIL_DETAIL="could not create the destination directory"
    return 1
  }

  run migrate_0_13_0_service_account_home

  [ "$status" -ne 0 ]
  [[ "$output" == *"could not create the destination directory"* ]]
  run marker_get service_account_home_migration
  [ "$status" -ne 0 ]
}

# Proves the migration actually re-renders an on-disk unit, not merely that
# it calls a function named like it would: starts from a unit whose HOME=
# still names the author's home (the exact pre-0.13.0 shape that crash-loops
# forever) and asserts the installed file is rewritten to the agent's own
# home afterward.
@test "the 0.13.0 migration re-renders an existing unit from the author's HOME to the agent's own" {
  nf_install_units_for_audit
  local unit="${NF_TEST_TMP}/system-units/novel-forge-opencode.service"
  sed_i "s|Environment=HOME=${NF_SERVICE_ACCOUNT_HOME}|Environment=HOME=${HOME}|" "$unit"
  grep -qxF "Environment=HOME=${HOME}" "$unit"

  NF_SERVICE_MANAGER=systemd
  nf_service_account_stage_opencode_credential() { :; }
  nf_verify_opencode_service_systemd() { :; }

  run migrate_0_13_0_service_account_home

  [ "$status" -eq 0 ]
  grep -qxF "Environment=HOME=${NF_SERVICE_ACCOUNT_HOME}" "$unit"
  run grep -c "Environment=HOME=${HOME}$" "$unit"
  [ "$output" = "0" ]
}

