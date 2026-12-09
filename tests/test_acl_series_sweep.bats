#!/usr/bin/env bats
# Exercises lib/migrations.sh's nf_create_series_staging() extension
# (enforce-canon-os-boundary Task 2.15): the same sweep that already creates
# .forge/staging/ for every series on every install, upgrade, and --repair
# run now also creates .forge/received/ and grants the service account's
# write ACL to both, against a real throwaway OS account and real POSIX
# ACLs. This is a distinct code path from lib/watcher.sh's own normaliser
# (tests/test_acl_normalizer.bats) — setup.sh's install/upgrade/--repair
# sweep, not the watcher's per-publish one — and is tested separately so a
# regression in either one is attributed correctly.

load 'helpers/common'

NF_SWEEP_TEST_ACCOUNT=""

setup() {
  nf_require_os_account_support
  nf_sandbox_setup
  nf_load_upgrade_libs

  NF_SWEEP_TEST_ACCOUNT="nf-test-sweep-${BATS_TEST_NUMBER:-0}-$$"
  nf_os_account_create "$NF_SWEEP_TEST_ACCOUNT"
  # macOS manages the runner's temporary root and does not grant another
  # account traverse through it from a mode bit alone; see the helper.
  nf_test_open_ancestors "$NF_TEST_TMP"
  chmod 711 "$NF_TEST_TMP"
  export NF_SERVICE_ACCOUNT_NAME="$NF_SWEEP_TEST_ACCOUNT"
}

teardown() {
  nf_os_account_remove "$NF_SWEEP_TEST_ACCOUNT"
  sudo rm -rf -- "${NF_TEST_TMP:-}" 2> /dev/null || true
  nf_sandbox_teardown
}

account_can() {
  local flag="$1" path="$2"
  local probe=0
  nf_acl_account_can "$NF_SWEEP_TEST_ACCOUNT" "$flag" "$path" || probe=$?
  if [[ $probe -eq 2 ]]; then
    echo "probe could not run as ${NF_SWEEP_TEST_ACCOUNT}: ${NF_ACL_PROBE_DETAIL}" >&2
    return 1
  fi
  return "$probe"
}

@test "the series sweep creates both staging and received and grants write to each" {
  mkdir -p "${NF_NOVELS_DIR}/myseries/canon"
  printf 'name: myseries\n' > "${NF_NOVELS_DIR}/myseries/SERIES.yaml"

  nf_create_series_staging

  [ -d "${NF_NOVELS_DIR}/myseries/.forge/staging" ]
  [ -d "${NF_NOVELS_DIR}/myseries/.forge/received" ]
  sudo -n -u "$NF_SWEEP_TEST_ACCOUNT" bash -c \
    "printf x > '${NF_NOVELS_DIR}/myseries/.forge/staging/probe.md'"
  sudo -n -u "$NF_SWEEP_TEST_ACCOUNT" bash -c \
    "printf x > '${NF_NOVELS_DIR}/myseries/.forge/received/probe.md'"
}

@test "a series hand-created after install gets its ACL from the next sweep, without administrator privilege" {
  # The exact scenario design.md names: the author follows AGENTS.md's
  # manual series-setup steps, then re-runs setup.sh (--repair, or a plain
  # invocation over an up-to-date install), which calls this same sweep.
  mkdir -p "${NF_NOVELS_DIR}/second-series/canon"
  printf 'name: second-series\n' > "${NF_NOVELS_DIR}/second-series/SERIES.yaml"

  run nf_create_series_staging
  [ "$status" -eq 0 ]

  sudo -n -u "$NF_SWEEP_TEST_ACCOUNT" bash -c \
    "printf x > '${NF_NOVELS_DIR}/second-series/.forge/staging/probe.md'"
}

@test "the sweep is skipped gracefully, not failed, when the service account does not exist yet" {
  unset NF_SERVICE_ACCOUNT_NAME
  mkdir -p "${NF_NOVELS_DIR}/myseries/canon"
  printf 'name: myseries\n' > "${NF_NOVELS_DIR}/myseries/SERIES.yaml"

  run nf_create_series_staging
  [ "$status" -eq 0 ]
  [ -d "${NF_NOVELS_DIR}/myseries/.forge/staging" ]
}

@test "re-running the sweep against an already-granted series changes nothing and still succeeds" {
  mkdir -p "${NF_NOVELS_DIR}/myseries/canon"
  printf 'name: myseries\n' > "${NF_NOVELS_DIR}/myseries/SERIES.yaml"
  nf_create_series_staging

  run nf_create_series_staging
  [ "$status" -eq 0 ]
  sudo -n -u "$NF_SWEEP_TEST_ACCOUNT" bash -c \
    "printf x > '${NF_NOVELS_DIR}/myseries/.forge/staging/probe-again.md'"
}
