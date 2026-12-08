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
    # `ls -le` prints the ordinary long-listing line first, then one ACL
    # entry per line beneath it; only the entry lines are the ACL itself.
    # `find` has no equivalent to offer here — this is not a directory
    # listing being parsed for filenames, it is the only way macOS exposes
    # an ACL as text.
    # shellcheck disable=SC2012
    ls -le "$path" 2> /dev/null | tail -n +2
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
