#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  nf_load_version_lib
  # shellcheck source=lib/migrations.sh
  source "${NF_REPO_ROOT}/lib/migrations.sh"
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
