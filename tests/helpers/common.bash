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
  nf_sandbox_opencode_stub
}

# Without this every suite inherits whichever OpenCode the developer happens
# to have installed, and migrate_0_12_0_service_command parses its --help to
# decide which subcommand starts the editor. That made seventeen upgrade
# tests pass on a workstation and fail on a CI runner, which installs no
# OpenCode at all. A sandboxed suite asserts what the framework does with an
# answer, never what one particular release replies, so the answer is fixed
# here; a suite that needs a different one sets NF_OPENCODE itself afterwards.
nf_sandbox_opencode_stub() {
  local bin="${NF_TEST_TMP}/stub-bin"

  mkdir -p "$bin"
  cat > "${bin}/opencode" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  --help | help)
    cat <<'HELP'
DESCRIPTION
  OpenCode

USAGE
  $ opencode [project] [flags] [command]

SUBCOMMANDS
  upgrade, update    Upgrade OpenCode to the latest or a specific version
  acp                Start an Agent Client Protocol server
  serve              Start the v2 API and web server
HELP
    ;;
  --version) printf 'opencode 2.4.5\n' ;;
  *) exit 0 ;;
esac
STUB
  chmod +x "${bin}/opencode"
  export NF_OPENCODE="${bin}/opencode"
}

nf_sandbox_teardown() {
  [[ -n "${NF_TEST_TMP:-}" && "${NF_TEST_TMP}" == *"novel-forge-test."* ]] || return 0
  # A test that created content with privilege -- the managed service's
  # status directory is owned by the service account at mode 2750 -- leaves
  # an unprivileged removal nothing it can do, and a teardown returning
  # non-zero fails a test whose every assertion passed. The guard above is
  # what makes escalating safe: it is the same path either way, and it is
  # refused unless it carries the sandbox marker.
  rm -rf -- "${NF_TEST_TMP}" 2> /dev/null && return 0
  sudo rm -rf -- "${NF_TEST_TMP}"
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

# The same disagreement, for paths only root can read. Both carry sudo
# because every caller asks about a file the service account owns at mode
# 600 inside a directory chain at mode 700.
nf_sudo_file_owner() {
  sudo stat -c '%U' "$1" 2>/dev/null || sudo stat -f '%Su' "$1"
}

nf_sudo_file_owner_mode() {
  sudo stat -c '%U:%a' "$1" 2>/dev/null || sudo stat -f '%Su:%Lp' "$1"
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

# Eight suites create a real throwaway OS account and grant it real ACLs,
# because the canon boundary cannot be proven any other way (see each
# suite's own header comment). This used to skip whenever `useradd` was
# missing, which skipped every macOS CI leg wholesale even though macOS has
# its own account-management tool (dscl) and, on a GitHub-hosted runner,
# passwordless sudo to drive it with. Narrowed per enforce-canon-os-boundary
# Task 7.13: it now skips only when account creation is genuinely
# impossible on this host — the platform's tool is missing, or there is no
# passwordless sudo — so CI runs these suites on both platforms and a
# developer's own machine without passwordless sudo still gets a named
# reason instead of sixty confusing useradd/dscl failures.
nf_require_os_account_support() {
  local os
  case "$(uname -s)" in
    Darwin*) os="macos" ;;
    *) os="linux" ;;
  esac

  if [[ "$os" == "linux" ]] && ! command -v useradd > /dev/null 2>&1; then
    skip "needs a throwaway OS account; useradd is unavailable on this host"
  fi
  if [[ "$os" == "macos" ]] && ! command -v dscl > /dev/null 2>&1; then
    skip "needs a throwaway OS account; dscl is unavailable on this host"
  fi
  if ! sudo -n true 2> /dev/null; then
    skip "needs passwordless sudo to create and remove a throwaway OS account (see enforce-canon-os-boundary task 7.13)"
  fi
}

# ─── Throwaway OS accounts (enforce-canon-os-boundary Task 7.13) ────────────
# The single place that creates and removes the real throwaway OS account
# every OS-boundary suite needs, so there is exactly one creation recipe to
# keep right and one cleanup path that can leak or, worse, reach a real
# account. Every caller names its own account — the existing
# nf-test-<suite>-<N>-$$ convention, kept per suite so a failure is
# attributable to the suite that caused it — and nf_os_account_remove
# refuses anything that does not start with "nf-test-", so a teardown bug
# (an empty name variable, a typo, a stray copy of the production name) can
# never reach outside what this harness itself provisioned, let alone the
# real novel-forge-agent account. Every function here requires NF_OS, so
# callers must source lib/platform.sh (directly, or via nf_load_*_lib)
# before using any of them; every suite that uses these already does, as
# part of loading the library the test itself exercises.

# Linux: the shape these suites have always used — a system account with no
# home directory of its own and a non-interactive shell. macOS: mirrors
# lib/service_account.sh's nf_sa_create_account_macos as closely as a
# disposable test fixture needs to — the same UID-band scan (200-499, below
# the Hide500Users/interactive-user threshold a real service account also
# stays under), a dedicated primary group created the same way
# (dseditgroup -o create), UserShell /usr/bin/false, and Password '*' so
# there is no usable password hash to authenticate with. It skips
# RealName/IsHidden and the admin/wheel/staff removal pass production
# additionally hardens with, because those exist only to keep the real
# service account invisible and un-loginnable in normal login surfaces,
# which no test here inspects — a throwaway test account only needs to
# exist and accept `sudo -n -u`. This branch has never executed on real
# macOS; it is unverified until CI's macos-latest leg runs it.
nf_os_account_create() {
  local name="$1"

  if [[ "$NF_OS" == "linux" ]]; then
    sudo useradd --system --no-create-home --shell /usr/sbin/nologin \
      "$name" > /dev/null 2>&1
  else
    local uid taken group_gid
    sudo dseditgroup -o create "$name" > /dev/null 2>&1 || return 1
    group_gid="$(dscl . -read "/Groups/${name}" PrimaryGroupID 2> /dev/null | awk '{print $2}')"
    taken="$(dscl . -list /Users UniqueID 2> /dev/null | awk '{print $2}')"
    for ((uid = 200; uid < 500; uid++)); do
      grep -qxF "$uid" <<< "$taken" || break
    done
    sudo dscl . -create "/Users/${name}" || return 1
    sudo dscl . -create "/Users/${name}" UserShell /usr/bin/false || return 1
    sudo dscl . -create "/Users/${name}" UniqueID "$uid" || return 1
    sudo dscl . -create "/Users/${name}" PrimaryGroupID "$group_gid" || return 1
    sudo dscl . -create "/Users/${name}" NFSHomeDirectory /var/empty || return 1
    sudo dscl . -create "/Users/${name}" Password '*' || return 1
    nf_os_account_wait_resolvable "$name" || return 1
  fi
}

# `chmod +a` resolves an account name to its GeneratedUID (GUID) through
# opendirectoryd before it can write an ACE naming it, and a local record
# dscl just created is not guaranteed to be resolvable by that path the
# instant dscl returns — real-world provisioning tools (Chef's own dscl
# user provider, among others) hit exactly this and work around it with a
# flush or a wait. Every caller here immediately follows account creation
# with an ACL grant naming the new account, so this blocks until the
# directory service itself reports a GUID for it rather than letting that
# race surface later as an unexplained "Permission denied" on whatever the
# grant was supposed to protect. Unverified on real macOS: this has never
# executed there before this host's account-creation suites were allowed
# to run past nf_require_os_account_support's prior useradd-only skip.
nf_os_account_wait_resolvable() {
  local name="$1"
  local waited=0

  sudo dscacheutil -flushcache > /dev/null 2>&1 || true
  while [[ -z "$(dscl . -read "/Users/${name}" GeneratedUID 2> /dev/null)" ]]; do
    if [[ $waited -ge 5 ]]; then
      echo "nf_os_account_wait_resolvable: ${name} never acquired a GeneratedUID" >&2
      return 1
    fi
    sleep 1
    waited=$((waited + 1))
  done
}

# Removes an account nf_os_account_create provisioned (or, for
# test_service_account.bats, one lib/service_account.sh's own
# nf_service_account_ensure() created under a test-chosen name). Refuses
# any name outside this harness's nf-test-* throwaway convention — this
# repository's "nothing is removed without proof the framework created it"
# rule, applied to its own test fixtures — and otherwise always succeeds,
# since teardown must complete whether or not the account still exists (a
# test may have removed it itself, or creation may have failed before this
# is ever reached).
nf_os_account_remove() {
  local name="$1"

  case "$name" in
    nf-test-*) : ;;
    *)
      echo "nf_os_account_remove: refusing to remove '${name}': does not match the nf-test-* throwaway pattern" >&2
      return 1
      ;;
  esac

  if [[ "$NF_OS" == "linux" ]]; then
    sudo userdel "$name" > /dev/null 2>&1 || true
  else
    sudo dscl . -delete "/Users/${name}" > /dev/null 2>&1 || true
    sudo dseditgroup -o delete "$name" > /dev/null 2>&1 || true
  fi
}

# Adds an already-created throwaway account to a secondary group —
# test_health_probe.bats's status-group readability scenario is the one
# place this harness needs group membership rather than an account's own
# primary group.
nf_os_account_add_to_group() {
  local name="$1" group="$2"

  if [[ "$NF_OS" == "linux" ]]; then
    sudo usermod -aG "$group" "$name"
  else
    sudo dseditgroup -o edit -a "$name" -t user "$group"
  fi
}

# A standalone group for the status-readability scenario above — distinct
# from an account's own primary group, which nf_os_account_create/_remove
# already manage.
nf_os_group_create() {
  local group="$1"
  if [[ "$NF_OS" == "linux" ]]; then
    sudo groupadd --system "$group"
  else
    sudo dseditgroup -o create "$group"
  fi
}

nf_os_group_remove() {
  local group="$1"
  if [[ "$NF_OS" == "linux" ]]; then
    sudo groupdel "$group" > /dev/null 2>&1 || true
  else
    sudo dseditgroup -o delete "$group" > /dev/null 2>&1 || true
  fi
}

# Recreates `group` bound to an explicit GID — needed only by the GID-drift
# test, which must force a GID the install record does NOT have; plain
# creation always picks the next free one, which groupdel followed by
# groupadd could easily reallocate right back to the original. dseditgroup
# has no flag for pinning a specific GID, so the macOS branch writes the
# dscl node directly, the same way nf_os_account_create's own macOS branch
# builds a user record field by field. Unverified on real macOS; see this
# file's nf_os_account_create for the identical caveat.
nf_os_group_create_with_gid() {
  local group="$1" gid="$2"
  if [[ "$NF_OS" == "linux" ]]; then
    sudo groupadd --gid "$gid" "$group"
  else
    sudo dscl . -create "/Groups/${group}"
    sudo dscl . -create "/Groups/${group}" PrimaryGroupID "$gid"
  fi
}

# Creates an account occupying `name` that Novel Forge itself did not
# create — no ownership token, no install-marker record — for exercising
# the name_conflict / fail-closed path lib/service_account.sh's own
# ownership-proof mechanism guards (test_service_account.bats and
# test_uninstall.bats both need exactly this fixture). Mirrors the shape
# nf_sa_create_account_linux/_macos() would have produced, minus this
# harness's own throwaway-account bookkeeping, since the point of these
# tests is the ownership proof, not the account's precise shape.
#
# The macOS branch sets UniqueID and PrimaryGroupID, not only RealName:
# `id -u` (what nf_sa_account_exists and nf_sa_account_uid both call) does
# not recognise a dscl user record until it carries a UniqueID, so a node
# with only RealName set would read as absent rather than name-conflicting
# — the opposite of what every caller of this fixture needs to prove. This
# branch has never executed on real macOS; it is unverified until CI's
# macos-latest leg runs it.
nf_os_account_create_foreign() {
  local name="$1" group="${2:-$1}" comment="${3:-a foreign, non-owned account}"

  if [[ "$NF_OS" == "linux" ]]; then
    sudo groupadd --system "$group"
    sudo useradd --system --no-create-home --shell /bin/bash \
      --gid "$group" --comment "$comment" "$name"
  else
    local uid taken group_gid
    sudo dseditgroup -o create "$group" > /dev/null 2>&1 || true
    group_gid="$(dscl . -read "/Groups/${group}" PrimaryGroupID 2> /dev/null | awk '{print $2}')"
    taken="$(dscl . -list /Users UniqueID 2> /dev/null | awk '{print $2}')"
    for ((uid = 200; uid < 500; uid++)); do
      grep -qxF "$uid" <<< "$taken" || break
    done
    sudo dscl . -create "/Users/${name}"
    sudo dscl . -create "/Users/${name}" UniqueID "$uid"
    sudo dscl . -create "/Users/${name}" PrimaryGroupID "$group_gid"
    sudo dscl . -create "/Users/${name}" RealName "$comment"
  fi
}

# Opens every ancestor of $1 so a throwaway account can reach a sandbox
# built under the runner's temporary root.
#
# The access-list entry is not a belt-and-braces duplicate of the mode bit
# above it. macOS gives each login a private /var/folders/<xx>/<hash>/T/
# chain that the OS itself manages, and those directories do not grant
# another account traverse from the "other" execute bit the way a plain
# mkdir'd directory does; an entry naming a principal is honoured where the
# bit is not. "everyone" rather than the account under test because the
# callers that need this most run before the account exists: the account is
# created by the migration they are exercising, so there is no name to put
# in an entry yet. Linux needs only the bit, which is why this failed on
# one platform alone.
nf_test_open_ancestors() {
  local dir="$1"
  while [[ "$dir" != "/" && -n "$dir" ]]; do
    chmod o+x "$dir" 2> /dev/null || sudo chmod o+x "$dir" 2> /dev/null || true
    if [[ "$(uname -s)" == "Darwin" ]]; then
      chmod +a "everyone allow search" "$dir" 2> /dev/null \
        || sudo chmod +a "everyone allow search" "$dir" 2> /dev/null || true
    fi
    dir="$(dirname "$dir")"
  done
}
