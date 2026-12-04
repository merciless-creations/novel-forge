#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  nf_load_upgrade_libs
}

teardown() {
  nf_sandbox_teardown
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
