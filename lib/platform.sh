#!/usr/bin/env bash
# platform.sh — OS detection and tool aliases for novel-forge
# Sourced by other scripts. Do not execute directly.
#
# NOTE: This file does NOT set -euo pipefail because it is sourced.
# Callers must set their own error handling.
#
# Every NF_* variable defined here is part of this module's public interface and
# is consumed by sourcing scripts, which shellcheck cannot see across.
# shellcheck disable=SC2034

# ─── OS Detection ───────────────────────────────────────────────────────────

detect_os() {
  case "$(uname -s)" in
    Linux*)  echo "linux" ;;
    Darwin*) echo "macos" ;;
    *)       echo "unsupported" ;;
  esac
}

NF_OS="$(detect_os)"

if [[ "$NF_OS" == "unsupported" ]]; then
  echo "ERROR: novel-forge only supports Linux and macOS." >&2
  exit 1
fi

# ─── Shell Config File ─────────────────────────────────────────────────────

detect_shell_config() {
  if [[ "$NF_OS" == "macos" ]]; then
    echo "${HOME}/.zshrc"
  else
    # Linux: prefer .bashrc, fall back to .profile
    if [[ -f "${HOME}/.bashrc" ]]; then
      echo "${HOME}/.bashrc"
    else
      echo "${HOME}/.profile"
    fi
  fi
}

NF_SHELL_CONFIG="$(detect_shell_config)"

# ─── Tool Paths ─────────────────────────────────────────────────────────────

# OpenCode binary — resolve dynamically, fall back to known location
if [[ -n "${NF_OPENCODE:-}" ]]; then
  : # caller supplied an explicit binary
elif command -v opencode &>/dev/null; then
  NF_OPENCODE="$(command -v opencode)"
elif [[ -x "${HOME}/.opencode/bin/opencode" ]]; then
  NF_OPENCODE="${HOME}/.opencode/bin/opencode"
else
  NF_OPENCODE="opencode"  # Will be caught by preflight check
fi

# uv (Python package manager)
if command -v uv &>/dev/null; then
  NF_UV="$(command -v uv)"
elif [[ -x "${HOME}/.local/bin/uv" ]]; then
  NF_UV="${HOME}/.local/bin/uv"
else
  NF_UV="uv"
fi

# pandoc
if command -v pandoc &>/dev/null; then
  NF_PANDOC="$(command -v pandoc)"
else
  NF_PANDOC="pandoc"  # Will be installed by setup
fi

# Docker
if command -v docker &>/dev/null; then
  NF_DOCKER="$(command -v docker)"
else
NF_DOCKER="docker"
fi

# ─── Tool Versions ──────────────────────────────────────────────────────────

nf_extract_version() {
  awk 'match($0, /[0-9]+([.][0-9]+)+/) { print substr($0, RSTART, RLENGTH); exit }'
}

nf_version_at_least() {
  local found="$1" required="$2"
  local -a found_parts required_parts
  local i found_part required_part

  IFS='.' read -r -a found_parts <<< "${found%%-*}"
  IFS='.' read -r -a required_parts <<< "${required%%-*}"

  for ((i = 0; i < 3; i++)); do
    found_part="${found_parts[i]:-0}"
    required_part="${required_parts[i]:-0}"
    found_part="${found_part//[!0-9]/}"
    required_part="${required_part//[!0-9]/}"
    if ((10#${found_part:-0} > 10#${required_part:-0})); then return 0; fi
    if ((10#${found_part:-0} < 10#${required_part:-0})); then return 1; fi
  done
}

nf_bash_version() {
  printf '%s\n' "${BASH_VERSION}" | nf_extract_version
}

nf_git_version() {
  git --version | nf_extract_version
}

nf_opencode_version() {
  "${NF_OPENCODE}" --version | nf_extract_version
}

# ─── OpenCode Serve Subcommand Detection ────────────────────────────────────
# The subcommand that starts a headless/web OpenCode server differs between
# releases: 1.x ships both `web` (opens the web interface) and `serve`
# (headless); 2.x dropped `web` entirely and kept `serve` as "Start the v2
# API and web server". Hardcoding either name breaks the other major version
# (a 2.x install fed `opencode web` fails every start with "Unrecognized
# flag" the moment --port is added, which is exactly the bug this function
# replaces), so this asks the installed binary itself, by parsing its own
# `--help` command listing, rather than branching on a version number this
# framework would have to keep in sync with every future OpenCode release.
# Result globals, not a captured stdout value: a caller that invoked this
# through "$(...)" would run it in a subshell, and a plain variable
# assignment made there never reaches the parent shell back out — the same
# reason every other detail-reporting function in this codebase (NF_ACL_FAIL_
# REASON, NF_SA_FAIL_REASON, NF_OWNED_DIRECTORY_RESULT, ...) reports through
# globals instead of a return-by-echo.
NF_OPENCODE_SERVE_COMMAND=""
NF_OPENCODE_SERVE_COMMAND_FAIL_DETAIL=""

# OpenCode has shipped two unrelated help layouts. The 1.x listing prefixes
# every command line with the program name ("  opencode serve   starts ..."),
# while 2.x drops that prefix and may list aliases on one line under an
# uppercase SUBCOMMANDS heading ("  upgrade, update   Upgrade OpenCode ...").
# Matching the name against the first column rather than against a whole-line
# pattern is what lets one reader answer for both, and is why the description
# text is split off first: a flag or a usage line never survives that split as
# a bare command name, so this cannot answer yes to prose that merely mentions
# the word.
nf_help_lists_subcommand() {
  local help_output="$1"
  local wanted="$2"

  LC_ALL=C awk -v want="$wanted" '
    {
      line = $0
      sub(/^[[:space:]]+/, "", line)
      sub(/^opencode[[:space:]]+/, "", line)
      split(line, columns, /[[:space:]][[:space:]]+/)
      total = split(columns[1], names, /[[:space:]]*,[[:space:]]*/)
      for (i = 1; i <= total; i++) {
        if (names[i] == want) {
          found = 1
        }
      }
    }
    END { exit(found ? 0 : 1) }
  ' <<< "$help_output"
}

nf_detect_opencode_serve_command() {
  local binary="$1"
  local help_output

  NF_OPENCODE_SERVE_COMMAND=""
  NF_OPENCODE_SERVE_COMMAND_FAIL_DETAIL=""
  help_output="$("$binary" --help 2>&1)"

  # `web` is preferred when both exist: it is what every existing template
  # and this project's README already document, and nothing about this
  # detector should change behaviour on a binary that still offers it.
  if nf_help_lists_subcommand "$help_output" web; then
    NF_OPENCODE_SERVE_COMMAND="web"
    return 0
  fi
  if nf_help_lists_subcommand "$help_output" serve; then
    NF_OPENCODE_SERVE_COMMAND="serve"
    return 0
  fi

  NF_OPENCODE_SERVE_COMMAND_FAIL_DETAIL="neither 'web' nor 'serve' is offered by '${binary} --help'; this OpenCode release cannot be started headlessly by this framework"
  return 1
}

nf_uv_version() {
  "${NF_UV}" --version | nf_extract_version
}

# ─── File Watcher Tool ──────────────────────────────────────────────────────

detect_file_watcher() {
  if [[ "$NF_OS" == "linux" ]]; then
    if command -v inotifywait &>/dev/null; then
      echo "inotifywait"
    else
      echo "missing"
    fi
  elif [[ "$NF_OS" == "macos" ]]; then
    if command -v fswatch &>/dev/null; then
      echo "fswatch"
    else
      echo "missing"
    fi
  fi
}

# ─── Desktop Notification Tool ──────────────────────────────────────────────

detect_notifier() {
  if [[ "$NF_OS" == "linux" ]]; then
    if command -v notify-send &>/dev/null; then
      echo "notify-send"
    else
      echo "missing"
    fi
  elif [[ "$NF_OS" == "macos" ]]; then
    # osascript is always available on macOS
    echo "osascript"
  fi
}

# ─── Package Manager ────────────────────────────────────────────────────────

detect_package_manager() {
  if [[ "$NF_OS" == "linux" ]]; then
    if command -v apt-get &>/dev/null; then
      echo "apt"
    elif command -v dnf &>/dev/null; then
      echo "dnf"
    elif command -v pacman &>/dev/null; then
      echo "pacman"
    else
      echo "unknown"
    fi
  elif [[ "$NF_OS" == "macos" ]]; then
    if command -v brew &>/dev/null; then
      echo "brew"
    else
      echo "missing"
    fi
  fi
}

NF_PKG_MANAGER="$(detect_package_manager)"

# ─── Package Install Wrappers ───────────────────────────────────────────────

pkg_install() {
  local pkg="$1"
  case "$NF_PKG_MANAGER" in
    apt)    sudo apt-get install -y "$pkg" ;;
    dnf)    sudo dnf install -y "$pkg" ;;
    pacman) sudo pacman -S --noconfirm "$pkg" ;;
    brew)   brew install "$pkg" ;;
    *)
      echo "ERROR: Cannot install '$pkg' — no supported package manager found." >&2
      echo "Please install '$pkg' manually and re-run setup." >&2
      return 1
      ;;
  esac
}

# ─── Service Manager ────────────────────────────────────────────────────────

detect_service_manager() {
  if [[ "$NF_OS" == "linux" ]]; then
    echo "systemd"
  elif [[ "$NF_OS" == "macos" ]]; then
    echo "launchd"
  fi
}

NF_SERVICE_MANAGER="$(detect_service_manager)"

# ─── Paths ──────────────────────────────────────────────────────────────────

# MCP server install locations
NF_MCP_DIR="${HOME}/.local/share/mcp-servers"
NF_GRAPHITI_DIR="${NF_MCP_DIR}/graphiti"
NF_LEGACY_WRITERS_WORKSHOP_DIR="${NF_MCP_DIR}/ai_writers_workshop"
NF_FALKORDB_LABEL="com.novel-forge.component=falkordb"
NF_VALIDATOR_BIN="${NF_VALIDATOR_BIN:-${HOME}/.local/bin/novel-forge-validator}"

# Service file locations
if [[ "$NF_SERVICE_MANAGER" == "systemd" ]]; then
  NF_SERVICE_DIR="${HOME}/.config/systemd/user"
elif [[ "$NF_SERVICE_MANAGER" == "launchd" ]]; then
  NF_SERVICE_DIR="${HOME}/Library/LaunchAgents"
fi

# ─── Intake Paths ───────────────────────────────────────────────────────────
# Derived from HOME and NF_NOVELS_DIR. Callers that change either one must call
# nf_resolve_paths again; the values are recomputed, never defaulted in place.

nf_resolve_paths() {
  NF_NOVELS_DIR="${NF_NOVELS_DIR:-${HOME}/novels}"
  NF_DROPZONE="${NF_DROPZONE:-${HOME}/DropZone}"

  NF_INBOX_DIR="${NF_NOVELS_DIR}/.inbox"
  NF_INBOX_TMP_DIR="${NF_INBOX_DIR}/tmp"
  NF_INBOX_READY_DIR="${NF_INBOX_DIR}/ready"
  NF_INBOX_QUARANTINE_DIR="${NF_INBOX_DIR}/quarantine"

  NF_ARCHIVE_DIR="${HOME}/.local/share/novel-forge/archive"
  NF_ARCHIVE_INDEX="${NF_ARCHIVE_DIR}/.checksums"
  NF_LOCK_PATH="${HOME}/.local/state/novel-forge/intake.lock"
}

nf_resolve_paths

# ─── Content Identity ───────────────────────────────────────────────────────

nf_sha256() {
  local path="$1"

  if command -v sha256sum &>/dev/null; then
    sha256sum "$path" | awk '{print $1}'
  elif command -v shasum &>/dev/null; then
    shasum -a 256 "$path" | awk '{print $1}'
  else
    log_error "No SHA-256 tool available (need sha256sum or shasum)."
    return 1
  fi
}

nf_file_size() {
  stat -c%s "$1" 2>/dev/null || stat -f%z "$1" 2>/dev/null
}

# JSON text is UTF-8 by contract. Validate bytes before values from the
# filesystem or external tools cross into a persisted JSON record.
nf_utf8_valid() {
  LC_ALL=C printf '%s' "$1" | iconv -f UTF-8 -t UTF-8 > /dev/null 2>&1
}

nf_bytes_hex() {
  local encoded

  encoded="$(LC_ALL=C printf '%s' "$1" | od -An -tx1 | tr -d ' \n')" || return 1
  printf 'hex:%s' "$encoded"
}

nf_file_mode() {
  stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"
}

# ─── Filesystem Ownership and ACL Inspection (lstat-based; never dereferences) ──
# Every function here reports the path's own data, not a symlink target's.
# GNU `stat` and BSD `stat` both default to lstat(2) semantics unless passed
# `-L`, which none of these calls do; a caller that wants the target's data
# must resolve the link itself first and decide that is the intended
# behaviour, rather than get it silently from a "metadata" call.

nf_file_owner_uid() {
  stat -c '%u' "$1" 2>/dev/null || stat -f '%u' "$1"
}

nf_file_owner_gid() {
  stat -c '%g' "$1" 2>/dev/null || stat -f '%g' "$1"
}

nf_file_owner_user() {
  stat -c '%U' "$1" 2>/dev/null || stat -f '%Su' "$1"
}

nf_file_owner_group() {
  stat -c '%G' "$1" 2>/dev/null || stat -f '%Sg' "$1"
}

# Raw ACL entry text for a single path, one entry per line, with no header
# commentary. Returns empty (not an error) when the platform's ACL tool is
# missing or the path carries only the base owner/group/other entries that a
# tool like `getfacl -s` would call nothing worth reporting; an empty ACL is
# a legitimate captured state, not a failure to capture.
#
# Callers MUST NOT pass a symlink here. Neither platform attaches a real ACL
# to a symlink itself — Linux's getfacl has no way to address one without
# falling through to the target, and macOS ACLs likewise describe whatever
# the link resolves to — so the only safe reading is "a symlink has no ACL
# of its own to capture," decided by the caller before this is reached.
nf_acl_text() {
  local path="$1"

  if [[ "$NF_OS" == "linux" ]]; then
    command -v getfacl > /dev/null 2>&1 || return 0
    getfacl --omit-header --absolute-names -p "$path" 2> /dev/null | grep -v '^$' || true
  elif [[ "$NF_OS" == "macos" ]]; then
    # `ls -lde` prints the ordinary long-listing line first, then one ACL
    # entry per line beneath it; only the entry lines are the ACL itself.
    # `find` has no equivalent to offer here — this is not a directory
    # listing being parsed for filenames, it is the only way macOS exposes
    # an ACL as text.
    #
    # `-d` is load-bearing: without it a directory argument makes ls list
    # the directory's CHILDREN, so capture would record the ACL of whatever
    # happened to be inside rather than the directory's own.
    #
    # Each entry comes back prefixed with a display index (" 0: ", " 1: ")
    # that is positional presentation, not part of `chmod +a`'s grammar;
    # replaying a line with its index attached fails. Stripping it here
    # makes captured text directly restorable and makes two captures of the
    # same ACL compare equal even when an unrelated entry shifted the
    # numbering.
    # shellcheck disable=SC2012
    ls -lde "$path" 2> /dev/null | tail -n +2 | sed 's/^[[:space:]]*[0-9][0-9]*:[[:space:]]*//'
  fi
}

# ─── ACL Grant Wrappers (service-account-isolation) ─────────────────────────
# enforce-canon-os-boundary Tasks 2.1, 2.2, 2.3, 2.4, 2.5, 2.7, 2.11-2.14,
# 2.17-2.18.
#
# Grants the service account read-and-traverse everywhere in the novels
# repository and write only in the narrow, named exceptions
# (service-account-isolation's "scoped access through ACLs" requirement):
# POSIX ACLs (`setfacl`) on Linux, native ACLs (`chmod +a`) on macOS, never
# plain Unix mode bits, because a file the author creates under a restrictive
# umask would otherwise carry no group-readable bits at all for the grant to
# ride on. Default/inherited ACL entries are exempt from the creating
# process's umask by design, which is what survives that case.
#
# Every tree-wide function here (nf_acl_grant_tree_*) walks physically: it is
# built on `find` with no `-L`/`--logical`/`-R` equivalent and explicitly
# skips any entry that is itself a symlink before issuing a single-path,
# non-recursive ACL command on it. No function here ever passes
# `--recursive`/`-R` to setfacl or `-R` to macOS `chmod +a`. An agent that
# legitimately owns its own staging area can create a symlink inside it
# pointing anywhere else on the machine; a recursive ACL command that
# followed that link would hand the agent a way to aim a privileged,
# author-run filesystem operation at any path the author can reach. The
# physical, skip-symlinks walk is what closes that off, and it is the exact
# reason this file's recursive grant functions double, unmodified, as the
# idempotent normaliser lib/watcher.sh calls on a schedule (Tasks 2.20-2.22):
# re-running the same walk over a tree that gained content via a move rather
# than a direct create brings that content into conformance, because the
# walk inspects whatever is on disk right now rather than relying on
# inheritance alone. lib/metadata.sh's capture walk uses the identical
# find-based, non-dereferencing discipline for the same reason.
#
# Failure reason codes recorded in NF_ACL_FAIL_REASON:
#   path_missing    the target path does not exist, or is itself a symlink
#                   where a symlink is never a valid grant target
#   acl_unsupported the target filesystem does not support this platform's
#                   ACL mechanism
#   grant_failed    the underlying setfacl/chmod +a command failed

NF_ACL_FAIL_REASON=""
NF_ACL_FAIL_DETAIL=""

# Probes whether $1 (a directory) sits on a filesystem that actually honours
# ACL changes, by applying a throwaway, self-targeted entry inside it and
# discarding it — not by trusting that the platform's ACL tool merely exists,
# since a tool can be installed while the underlying filesystem (a network
# mount, an exotic local filesystem) rejects the ACL syscalls it issues.
nf_acl_filesystem_capable() {
  local dir="$1"
  local probe rc=0

  [[ -d "$dir" ]] || return 1
  probe="${dir%/}/.nf-acl-capability-probe.$$"

  if [[ "$NF_OS" == "linux" ]]; then
    command -v setfacl > /dev/null 2>&1 || return 1
    command -v getfacl > /dev/null 2>&1 || return 1
    : > "$probe" 2> /dev/null || return 1
    setfacl -m "u:$(id -u):r" "$probe" 2> /dev/null || rc=1
    getfacl -p "$probe" > /dev/null 2>&1 || rc=1
    rm -f "$probe"
    return "$rc"
  else
    : > "$probe" 2> /dev/null || return 1
    chmod +a "$(id -un) allow read" "$probe" 2> /dev/null || rc=1
    rm -f "$probe"
    return "$rc"
  fi
}

# Translates this file's small, platform-neutral grant vocabulary into a
# Linux setfacl permission string. "X" (capital) grants execute only to a
# directory or to a path that already has execute permission for someone,
# which is exactly what lets a single recursive pass grant read-and-traverse
# without making every plain file in a staging area spuriously executable.
nf_acl_perm_string_linux() {
  case "$1" in
    read_traverse) printf 'rX' ;;
    write | read_write) printf 'rwX' ;;
    read_execute) printf 'rx' ;;
    read_only) printf 'r' ;;
    traverse_only) printf 'x' ;;
    *) return 1 ;;
  esac
}

nf_acl_set_linux() {
  local path="$1" account="$2" mode="$3"
  local perm
  perm="$(nf_acl_perm_string_linux "$mode")" || return 1
  setfacl -m "u:${account}:${perm}" "$path"
}

# Default ACLs can only be carried by a directory; applying this to a file is
# a silent no-op rather than an error, so a caller walking a mixed tree never
# needs to branch on type itself.
nf_acl_set_default_linux() {
  local path="$1" account="$2" mode="$3"
  local perm
  [[ -d "$path" ]] || return 0
  perm="$(nf_acl_perm_string_linux "$mode")" || return 1
  setfacl -d -m "u:${account}:${perm}" "$path"
}

# macOS ACE permission words differ by whether the target is a directory
# (list/search cover read/traverse; add_file/add_subdirectory/delete_child
# cover write) or a non-directory file (read/write/append/execute apply
# directly), per chmod(1)'s own documented permission vocabulary.
nf_acl_ace_string_macos() {
  local mode="$1" kind="$2"
  case "${mode}:${kind}" in
    read_traverse:dir) printf 'list,search' ;;
    read_traverse:file) printf 'read' ;;
    write:dir | read_write:dir) printf 'list,search,add_file,add_subdirectory,delete_child' ;;
    write:file | read_write:file) printf 'read,write,append' ;;
    read_execute:file) printf 'read,execute' ;;
    read_only:file) printf 'read' ;;
    traverse_only:dir) printf 'search' ;;
    *) return 1 ;;
  esac
}

# Not executable or verifiable from this Linux development machine; written
# to the documented chmod(1) ACE grammar, matching the same unverified-macOS
# caveat already recorded for lib/service_account.sh's macOS functions.
nf_acl_set_macos() {
  local path="$1" account="$2" mode="$3"
  local kind="file" perm
  [[ -d "$path" ]] && kind="dir"
  perm="$(nf_acl_ace_string_macos "$mode" "$kind")" || return 1
  chmod +a "${account} allow ${perm}" "$path"
}

# file_inherit/directory_inherit make this ACE apply to content created
# directly inside the directory afterward; it is never retroactive to
# pre-existing or moved-in content, which is exactly why
# nf_acl_grant_tree_read/_write below apply the plain (non-default) entry to
# every existing path directly rather than relying on this alone (Task 2.4's
# macOS retrofit).
nf_acl_set_default_macos() {
  local path="$1" account="$2" mode="$3"
  local perm
  [[ -d "$path" ]] || return 0
  perm="$(nf_acl_ace_string_macos "$mode" dir)" || return 1
  chmod +a "${account} allow ${perm},file_inherit,directory_inherit" "$path"
}

nf_acl_set() {
  local path="$1" account="$2" mode="$3"
  if [[ "$NF_OS" == "linux" ]]; then
    nf_acl_set_linux "$path" "$account" "$mode"
  else
    nf_acl_set_macos "$path" "$account" "$mode"
  fi
}

nf_acl_set_default() {
  local path="$1" account="$2" mode="$3"
  if [[ "$NF_OS" == "linux" ]]; then
    nf_acl_set_default_linux "$path" "$account" "$mode"
  else
    nf_acl_set_default_macos "$path" "$account" "$mode"
  fi
}

# The physical, non-recursive-command tree walk every grant and every
# normaliser reapplication in this capability is built on. See this
# section's header for why `-R`/`--recursive` is never used instead.
nf_acl_walk_grant() {
  local root="$1" account="$2" mode="$3" with_default="${4:-0}"
  local entry failed=0

  NF_ACL_FAIL_REASON=""
  NF_ACL_FAIL_DETAIL=""

  if [[ -L "$root" ]]; then
    NF_ACL_FAIL_REASON="path_missing"
    NF_ACL_FAIL_DETAIL="${root} is a symlink; refusing to grant through it"
    return 1
  fi
  if [[ ! -e "$root" ]]; then
    NF_ACL_FAIL_REASON="path_missing"
    NF_ACL_FAIL_DETAIL="${root} does not exist"
    return 1
  fi

  while IFS= read -r -d '' entry; do
    if [[ -L "$entry" ]]; then
      continue # never dereferenced, never granted, never traversed through
    elif [[ -d "$entry" ]]; then
      nf_acl_set "$entry" "$account" "$mode" || failed=1
      if [[ "$with_default" == 1 ]]; then
        nf_acl_set_default "$entry" "$account" "$mode" || failed=1
      fi
    elif [[ -f "$entry" ]]; then
      nf_acl_set "$entry" "$account" "$mode" || failed=1
    fi
  done < <(find "$root" -print0)

  if [[ $failed -ne 0 ]]; then
    NF_ACL_FAIL_REASON="grant_failed"
    NF_ACL_FAIL_DETAIL="could not apply the ${mode} ACL to every path under ${root}"
    return 1
  fi
}

# Task 2.1: repository-wide read and traverse, with default entries so
# content created later inherits without a separate install step (Task 2.3).
nf_acl_grant_tree_read() {
  nf_acl_walk_grant "$1" "$2" read_traverse 1
}

# Tasks 2.2, 2.3, 2.7: write-only exceptions (staging, received), same
# default-entry treatment. Task 2.4's macOS retrofit is this same function:
# it applies the plain ACE to every existing path directly, not only the
# inheritable one.
nf_acl_grant_tree_write() {
  nf_acl_walk_grant "$1" "$2" write 1
}

# Task 2.12: OpenCode's own XDG application directories need read and write.
nf_acl_grant_tree_read_write() {
  nf_acl_walk_grant "$1" "$2" read_write 1
}

# A single, non-recursive, non-default grant for one existing leaf path
# (never a directory tree): the OpenCode binary (2.11), (macOS only) the
# secret-store env file (2.13), and the pre-created
# `.inbox/ready/<job>/processed.json` the watcher provisions per job (2.8).
# That last one is why the write grant is a leaf grant and not a tree grant:
# the agent must close its own job and must not gain create or write rights
# anywhere else under `.inbox/`.
nf_acl_grant_leaf() {
  local path="$1" account="$2" mode="$3"

  NF_ACL_FAIL_REASON=""
  NF_ACL_FAIL_DETAIL=""

  if [[ ! -e "$path" || -L "$path" ]]; then
    NF_ACL_FAIL_REASON="path_missing"
    NF_ACL_FAIL_DETAIL="${path} does not exist or is a symlink"
    return 1
  fi
  nf_acl_set "$path" "$account" "$mode" || {
    NF_ACL_FAIL_REASON="grant_failed"
    NF_ACL_FAIL_DETAIL="could not grant ${mode} on ${path}"
    return 1
  }
}

nf_acl_grant_binary_read_execute() {
  nf_acl_grant_leaf "$1" "$2" read_execute
}

nf_acl_grant_file_read_only() {
  nf_acl_grant_leaf "$1" "$2" read_only
}

nf_acl_grant_file_read_write() {
  nf_acl_grant_leaf "$1" "$2" read_write
}

# Walks from dirname(target) up to and including stop_at (defaulting to
# $HOME), printing one ancestor directory per line, innermost first. Shared
# between setup.sh's metadata-baseline capture and this file's ancestor
# traverse grant (below) so the two always agree on exactly which ancestors
# are in scope — the metadata-capture requirement and the off-repository
# access requirement both describe the identical chain. The filesystem root
# itself is never printed: every mainstream filesystem already leaves "/"
# traversable by every principal, which is also why the pre-existing
# metadata-baseline capture never captured it.
nf_path_ancestors() {
  local target="$1"
  local stop_at="${2:-$HOME}"
  local dir

  dir="$(dirname "$target")"
  while [[ "$dir" != "$stop_at" && "$dir" != "/" && "$dir" != "." ]]; do
    printf '%s\n' "$dir"
    dir="$(dirname "$dir")"
  done
  [[ "$dir" == "$stop_at" ]] && printf '%s\n' "$dir"
}

# Task 2.14: traverse-only on every ancestor between stop_at (the author's
# home, or the filesystem root for a path outside it) and target. Granting a
# leaf path, or substituting a literal path into a service unit, confers
# nothing if a closed ancestor sits between the two.
nf_acl_grant_ancestors_traverse() {
  local target="$1" account="$2" stop_at="${3:-$HOME}"
  local dir

  NF_ACL_FAIL_REASON=""
  NF_ACL_FAIL_DETAIL=""

  while IFS= read -r dir; do
    # An ancestor the account can already walk through needs no entry, and
    # adding one anyway means mutating directories this framework does not
    # own: a shared /tmp, /usr, or / may refuse the change outright, which
    # would fail an installation over access the account already has.
    if nf_acl_account_can "$account" x "$dir"; then
      continue
    fi
    nf_acl_set "$dir" "$account" traverse_only || {
      # The comment above commits to not failing an installation over a
      # directory this framework does not own, and this is where that has
      # to hold: / sits on a read-only system volume on macOS, so the
      # change is refused outright. Refused is only a problem when the
      # account cannot already walk through, which it must be able to
      # prove, not be assumed.
      if nf_acl_account_can "$account" x "$dir"; then
        continue
      fi
      NF_ACL_FAIL_REASON="grant_failed"
      NF_ACL_FAIL_DETAIL="could not grant traverse access on ${dir}"
      return 1
    }
  done < <(nf_path_ancestors "$target" "$stop_at")
}

# Real-UID check, not an ACL-text parse: asks the kernel the same question a
# real write attempt would, through the one real principal boundary this
# host actually has, without the full real-syscall primitive-and-invariant
# battery canon-write-prevention's verification requirement reserves for a
# disposable privileged CI environment (Task Group 7, not this function).
# Answers one access question about one path, asked as the account itself.
# The sentinel in the output is what makes the answer trustworthy: a bare
# `test` exits 1 both when the access is denied and when sudo could not run
# the check at all, and a caller that reads "could not ask" as "cannot
# write" reports a boundary it never verified. Returns 0 for yes, 1 for no,
# and 2 for could-not-determine with the reason in NF_ACL_PROBE_DETAIL.
nf_acl_account_can() {
  local account="$1" flag="$2" path="$3" answer

  NF_ACL_PROBE_DETAIL=""
  answer="$(sudo -n -u "$account" sh -c \
    'if test -'"$flag"' "$1"; then echo nf-probe-yes; else echo nf-probe-no; fi' \
    nf-probe "$path" 2>&1)"

  # The sentinel is matched wherever it lands, not only at the end. stderr
  # is unbuffered and the captured stdout is not, so a warning the shell
  # emits about the working directory can arrive either side of the answer;
  # anchoring to the end makes the verdict depend on that race and returns
  # "could not ask" for a question that was answered.
  case "$answer" in
    *nf-probe-yes*) return 0 ;;
    *nf-probe-no*) return 1 ;;
    *)
      NF_ACL_PROBE_DETAIL="${answer:-sudo -u ${account} produced no output}"
      return 2
      ;;
  esac
}

# Task 2.17: walks the whole repository and confirms nothing outside the
# enumerated write exceptions (each series' .forge/staging/ and
# .forge/received/, and the repository-root .forge/received/) is writable by
# the service account.
nf_acl_verify_no_unexpected_write() {
  local novels_dir="$1" account="$2"
  local entry rel probe failed=0

  NF_ACL_FAIL_REASON=""
  NF_ACL_FAIL_DETAIL=""

  [[ -d "$novels_dir" ]] || return 0

  while IFS= read -r -d '' entry; do
    [[ -L "$entry" ]] && continue
    rel="${entry#"${novels_dir}"/}"
    case "$rel" in
      .forge/staging | .forge/staging/* | */.forge/staging | */.forge/staging/*) continue ;;
      .forge/received | .forge/received/* | */.forge/received | */.forge/received/*) continue ;;
      .inbox/ready/*/processed.json) continue ;;
    esac
    probe=0
    nf_acl_account_can "$account" w "$entry" || probe=$?
    if [[ $probe -eq 0 ]]; then
      NF_ACL_FAIL_DETAIL="${NF_ACL_FAIL_DETAIL}${entry}"$'\n'
      failed=1
    elif [[ $probe -eq 2 ]]; then
      NF_ACL_FAIL_REASON="probe_unavailable"
      NF_ACL_FAIL_DETAIL="could not ask whether ${account} can write ${entry}: ${NF_ACL_PROBE_DETAIL}"
      return 1
    fi
  done < <(find "$novels_dir" -print0)

  if [[ $failed -ne 0 ]]; then
    NF_ACL_FAIL_REASON="writable_beyond_enumerated"
    return 1
  fi
}

# Job identifiers are generated, never derived from a dropped filename.
# The output contains only lowercase hexadecimal characters and hyphens.
nf_new_job_id() {
  if command -v uuidgen &>/dev/null; then
    uuidgen | tr '[:upper:]' '[:lower:]'
  elif [[ -r /proc/sys/kernel/random/uuid ]]; then
    cat /proc/sys/kernel/random/uuid
  else
    printf '%s-%s-%s\n' "$(date -u +%s)" "$$" "${RANDOM}${RANDOM}"
  fi
}

# ─── Utility Functions ──────────────────────────────────────────────────────

log_info() {
  echo "[novel-forge] $*"
}

log_warn() {
  echo "[novel-forge] WARNING: $*" >&2
}

log_error() {
  echo "[novel-forge] ERROR: $*" >&2
}

log_ok() {
  echo "[novel-forge] ✓ $*"
}

# ─── Portable sed -i ────────────────────────────────────────────────────────
# macOS sed requires -i '' (empty string arg), Linux sed uses -i with no arg.
# Use this wrapper everywhere instead of raw `sed -i`.

sed_i() {
  if [[ "$NF_OS" == "macos" ]]; then
    sed -i '' "$@"
  else
    sed -i "$@"
  fi
}

prompt_yes_no() {
  local question="$1"
  local default="${2:-y}"
  local yn

  if [[ "$default" == "y" ]]; then
    read -r -p "[novel-forge] $question [Y/n] " yn
    yn="${yn:-y}"
  else
    read -r -p "[novel-forge] $question [y/N] " yn
    yn="${yn:-n}"
  fi

  case "$yn" in
    [Yy]*) return 0 ;;
    *)     return 1 ;;
  esac
}

prompt_value() {
  local question="$1"
  local var_name="$2"
  local default="${3:-}"
  local value

  # A closed stdin makes read return non-zero, which would abort a caller running
  # under set -e before it can apply its own fallback. End of input is a real
  # answer here: the user supplied nothing.
  if [[ -n "$default" ]]; then
    read -r -p "[novel-forge] $question [$default]: " value || value=""
    value="${value:-$default}"
  else
    read -r -p "[novel-forge] $question: " value || value=""
  fi

  # Safe variable assignment — no eval, no injection risk
  printf -v "$var_name" '%s' "$value"
}

prompt_secret() {
  local question="$1"
  local var_name="$2"
  local value

  read -r -s -p "[novel-forge] $question: " value
  echo  # newline after hidden input

  # Safe variable assignment — no eval, no injection risk
  printf -v "$var_name" '%s' "$value"
}

# Bounded wait for a command, in place of timeout(1), which GNU coreutils
# provides and macOS does not. Returns 124 when the command outlives the
# budget, matching timeout(1) so callers can tell a slow command from a
# failing one. Output redirection applied to this call reaches the command.
nf_run_with_timeout() {
  local seconds="$1"
  shift

  local pid waited=0

  "$@" &
  pid=$!

  while kill -0 "$pid" 2> /dev/null; do
    if [[ $waited -ge $seconds ]]; then
      kill -TERM "$pid" 2> /dev/null
      sleep 2
      kill -KILL "$pid" 2> /dev/null
      wait "$pid" 2> /dev/null || true
      return 124
    fi
    sleep 1
    waited=$((waited + 1))
  done

  wait "$pid"
}
