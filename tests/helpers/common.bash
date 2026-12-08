#!/usr/bin/env bash
# Sandbox helpers. Every test runs against a throwaway HOME so that sourcing
# framework libraries can never read or mutate the developer's real install.

NF_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

nf_sandbox_setup() {
  NF_TEST_TMP="$(mktemp -d "${BATS_TMPDIR:-/tmp}/novel-forge-test.XXXXXX")"
  export NF_TEST_TMP

  export HOME="${NF_TEST_TMP}/home"
  export NF_CONFIG_DIR="${HOME}/.config/novel-forge"
  export NF_INSTALL_MARKER="${NF_CONFIG_DIR}/install-state"
  export NF_NOVELS_DIR="${HOME}/novels"

  mkdir -p "${HOME}"
}

nf_sandbox_teardown() {
  [[ -n "${NF_TEST_TMP:-}" && "${NF_TEST_TMP}" == *"novel-forge-test."* ]] || return 0
  rm -rf -- "${NF_TEST_TMP}"
}

nf_load_version_lib() {
  # shellcheck source=lib/version.sh
  source "${NF_REPO_ROOT}/lib/version.sh"
}

# Mirrors the libraries setup.sh loads, in the same order, so migration tests
# exercise the environment migrations actually run in.
nf_load_upgrade_libs() {
  export NF_DROPZONE="${HOME}/DropZone"

  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  # shellcheck source=lib/notify.sh
  source "${NF_REPO_ROOT}/lib/notify.sh"
  # shellcheck source=lib/intake.sh
  source "${NF_REPO_ROOT}/lib/intake.sh"
  # shellcheck source=lib/version.sh
  source "${NF_REPO_ROOT}/lib/version.sh"
  # shellcheck source=lib/deploy.sh
  source "${NF_REPO_ROOT}/lib/deploy.sh"
  # shellcheck source=lib/migrations.sh
  source "${NF_REPO_ROOT}/lib/migrations.sh"

  export NF_PAYLOAD_DIR="${NF_REPO_ROOT}/templates"
  nf_resolve_paths
}

nf_load_deploy_lib() {
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  # shellcheck source=lib/notify.sh
  source "${NF_REPO_ROOT}/lib/notify.sh"
  # shellcheck source=lib/version.sh
  source "${NF_REPO_ROOT}/lib/version.sh"
  # shellcheck source=lib/deploy.sh
  source "${NF_REPO_ROOT}/lib/deploy.sh"

  nf_deploy_reset
}

nf_load_intake_lib() {
  export NF_DROPZONE="${HOME}/DropZone"

  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  # shellcheck source=lib/notify.sh
  source "${NF_REPO_ROOT}/lib/notify.sh"
  # shellcheck source=lib/intake.sh
  source "${NF_REPO_ROOT}/lib/intake.sh"

  nf_resolve_paths
  nf_stub_notifications
  nf_intake_ensure_dirs

  NF_FILE_SETTLE_INTERVAL=0
  NF_FILE_SETTLE_TIMEOUT=2
}

# Desktop notifications are replaced with an appendable log so that tests can
# assert on what the author was told without touching the desktop session.
nf_stub_notifications() {
  export NF_NOTIFY_LOG="${NF_TEST_TMP}/notifications.log"
  : > "${NF_NOTIFY_LOG}"

  # This deliberate override is invoked indirectly through the code under test.
  # shellcheck disable=SC2329
  nf_notify() {
    printf '%s|%s|%s\n' "${1:-}" "${2:-}" "${3:-}" >> "${NF_NOTIFY_LOG}"
  }
}

nf_notifications() {
  cat "${NF_NOTIFY_LOG}" 2>/dev/null || true
}

nf_ready_jobs() {
  find "${NF_INBOX_READY_DIR}" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort
}

nf_quarantined_jobs() {
  find "${NF_INBOX_QUARANTINE_DIR}" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort
}

nf_manifest_field() {
  python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8")).get(sys.argv[2]))' "$1" "$2"
}

# GNU and BSD stat disagree on both the flag and the format specifier.
nf_file_mode() {
  stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"
}

nf_fake_legacy_install() {
  local novels="${NF_NOVELS_DIR}"

  mkdir -p "${novels}/.novel-forge" \
           "${novels}/.opencode/skills" \
           "${HOME}/.local/bin"

  touch "${novels}/.novel-forge/watcher.sh" \
        "${novels}/AGENTS.md" \
        "${HOME}/.local/bin/novel-forge-watcher"
  printf '%s\n' '{}' > "${novels}/opencode.json"

  for skill in continuity-checker prose-auditor world-bible manuscript-processor; do
    mkdir -p "${novels}/.opencode/skills/${skill}"
    touch "${novels}/.opencode/skills/${skill}/SKILL.md"
  done
}

nf_fake_partial_install() {
  mkdir -p "${NF_NOVELS_DIR}"
  touch "${NF_NOVELS_DIR}/AGENTS.md"
}

# These suites create a real throwaway OS account and grant it real ACLs,
# because the canon boundary cannot be proven any other way. `useradd` is
# Linux-only, so on any other platform they cannot run at all. Declared here
# with its reason rather than left to fail sixty times with a confusing
# message: the gap this leaves is recorded against the macOS verification
# task, not hidden.
nf_require_os_account_support() {
  if ! command -v useradd > /dev/null 2>&1; then
    skip "needs a throwaway OS account; useradd is unavailable on this platform (see enforce-canon-os-boundary task 7.13)"
  fi
}

nf_test_open_ancestors() {
  local dir="$1"
  while [[ "$dir" != "/" && -n "$dir" ]]; do
    chmod o+x "$dir" 2> /dev/null || sudo chmod o+x "$dir" 2> /dev/null || true
    dir="$(dirname "$dir")"
  done
}
