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
        "${novels}/opencode.json" \
        "${HOME}/.local/bin/novel-forge-watcher"

  for skill in continuity-checker prose-auditor world-bible manuscript-processor; do
    mkdir -p "${novels}/.opencode/skills/${skill}"
    touch "${novels}/.opencode/skills/${skill}/SKILL.md"
  done
}

nf_fake_partial_install() {
  mkdir -p "${NF_NOVELS_DIR}"
  touch "${NF_NOVELS_DIR}/AGENTS.md"
}
