#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  nf_load_version_lib
}

teardown() {
  nf_sandbox_teardown
}

@test "version_compare orders releases" {
  [ "$(version_compare 0.1.0 0.2.0)" = "-1" ]
  [ "$(version_compare 0.2.0 0.1.0)" = "1" ]
  [ "$(version_compare 0.2.0 0.2.0)" = "0" ]
  [ "$(version_compare 1.0.0 0.9.9)" = "1" ]
  [ "$(version_compare 0.2 0.2.0)" = "0" ]
  [ "$(version_compare 0.10.0 0.9.0)" = "1" ]
}

@test "marker round-trips keys" {
  run marker_exists
  [ "$status" -ne 0 ]

  marker_set framework_version 0.2.0
  marker_set installed_at 2026-12-03T00:00:00Z

  run marker_exists
  [ "$status" -eq 0 ]
  [ "$(marker_get framework_version)" = "0.2.0" ]
  [ "$(marker_get installed_at)" = "2026-12-03T00:00:00Z" ]
}

@test "marker_set replaces rather than appends" {
  marker_set framework_version 0.1.0
  marker_set framework_version 0.2.0

  [ "$(grep -c '^framework_version=' "${NF_INSTALL_MARKER}")" = "1" ]
  [ "$(marker_get framework_version)" = "0.2.0" ]
}

@test "marker rejects keys and values that would corrupt the file" {
  run marker_set "bad key" value
  [ "$status" -ne 0 ]

  run marker_set good_key "line1
line2"
  [ "$status" -ne 0 ]
}

@test "marker file is not world readable" {
  marker_set framework_version 0.2.0
  [ "$(nf_file_mode "${NF_INSTALL_MARKER}")" = "600" ]
}

@test "state is absent when nothing is installed" {
  [ "$(detect_install_state)" = "absent" ]
}

@test "state is legacy when a complete install has no marker" {
  nf_fake_legacy_install
  [ "$(detect_install_state)" = "legacy" ]
}

@test "state is partial when an incomplete install has no marker" {
  nf_fake_partial_install
  [ "$(detect_install_state)" = "partial" ]
}

@test "state is current when the marker matches this framework version" {
  nf_fake_legacy_install
  marker_record_install "${NF_FRAMEWORK_VERSION}"
  [ "$(detect_install_state)" = "current" ]
}

@test "state is newer when the marker records a later version" {
  nf_fake_legacy_install
  marker_record_install "99.0.0"
  [ "$(detect_install_state)" = "newer" ]
}

@test "state is outdated when the marker records an older version" {
  nf_fake_legacy_install
  marker_record_install "0.1.0"
  [ "$(detect_install_state)" = "outdated" ]
}

@test "outdated installs resolve to the version they recorded" {
  nf_fake_legacy_install
  marker_record_install "0.1.5"
  [ "$(effective_installed_version outdated)" = "0.1.5" ]
}

@test "marker_unset removes a key and leaves the rest" {
  marker_set "framework_version" "0.2.0"
  marker_set "failed_migration" "migrate_broken"
  marker_unset "failed_migration"
  [ "$(marker_get framework_version)" = "0.2.0" ]
  run marker_get "failed_migration"
  [ "$status" -ne 0 ]
}

@test "state is indeterminate when the marker exists but records no version" {
  mkdir -p "${NF_CONFIG_DIR}"
  echo "installed_at=2026-12-03T00:00:00Z" > "${NF_INSTALL_MARKER}"

  run detect_install_state
  [ "$status" -ne 0 ]
  [ "$output" = "indeterminate" ]
}

@test "state is partial when the marker proves ownership but records no version" {
  mkdir -p "${NF_CONFIG_DIR}"
  printf '%s\n' \
    'installed_at=2026-12-03T00:00:00Z' \
    'owned_service_account_name=novel-forge-agent' \
    'owned_service_account_token=abc123' > "${NF_INSTALL_MARKER}"

  run detect_install_state
  [ "$status" -eq 0 ]
  [ "$output" = "partial" ]
}

@test "legacy installs resolve to the pre-marker version" {
  nf_fake_legacy_install
  [ "$(effective_installed_version legacy)" = "${NF_PRE_MARKER_VERSION}" ]
}

@test "marked installs resolve to the recorded version" {
  nf_fake_legacy_install
  marker_record_install "0.1.5"
  [ "$(effective_installed_version current)" = "0.1.5" ]
}

@test "absent and partial installs have no effective version" {
  run effective_installed_version absent
  [ "$status" -ne 0 ]

  run effective_installed_version partial
  [ "$status" -ne 0 ]
}

@test "missing_components names what a partial install lacks" {
  nf_fake_partial_install
  run missing_components
  [ "$status" -eq 0 ]
  [[ "$output" == *"watcher.sh"* ]]
  [[ "$output" == *"novel-forge-watcher"* ]]
  [[ "$output" != *"AGENTS.md"* ]]
}

@test "marker_record_install stamps a UTC timestamp" {
  marker_record_install
  [ "$(marker_get framework_version)" = "${NF_FRAMEWORK_VERSION}" ]
  [[ "$(marker_get installed_at)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]
}
