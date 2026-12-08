#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  nf_load_upgrade_libs
}

teardown() {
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
