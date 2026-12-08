#!/usr/bin/env bash
# version.sh — framework version, install marker, and install-state detection
# Sourced by other scripts. Do not execute directly.
#
# NOTE: This file does NOT set -euo pipefail because it is sourced.
# Callers must set their own error handling.
#
# Every NF_* variable defined here is part of this module's public interface and
# is consumed by sourcing scripts, which shellcheck cannot see across.
# shellcheck disable=SC2034

NF_FRAMEWORK_VERSION="0.11.0"
NF_PRE_MARKER_VERSION="0.1.0"

NF_CONFIG_DIR="${NF_CONFIG_DIR:-${HOME}/.config/novel-forge}"
NF_INSTALL_MARKER="${NF_INSTALL_MARKER:-${NF_CONFIG_DIR}/install-state}"

# ─── Version comparison ─────────────────────────────────────────────────────

version_compare() {
  local a="$1" b="$2"
  local -a a_parts b_parts
  local i a_field b_field

  IFS='.' read -r -a a_parts <<< "${a%%-*}"
  IFS='.' read -r -a b_parts <<< "${b%%-*}"

  for ((i = 0; i < 3; i++)); do
    a_field="${a_parts[i]:-0}"
    b_field="${b_parts[i]:-0}"
    a_field="${a_field//[!0-9]/}"
    b_field="${b_field//[!0-9]/}"
    if ((10#${a_field:-0} > 10#${b_field:-0})); then echo "1"; return 0; fi
    if ((10#${a_field:-0} < 10#${b_field:-0})); then echo "-1"; return 0; fi
  done

  echo "0"
}

# ─── Install marker ─────────────────────────────────────────────────────────

marker_exists() {
  [[ -f "${NF_INSTALL_MARKER}" ]]
}

marker_get() {
  local key="$1" line value

  marker_exists || return 1

  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      "${key}="*)
        value="${line#*=}"
        echo "$value"
        return 0
        ;;
    esac
  done < "${NF_INSTALL_MARKER}"

  return 1
}

marker_set() {
  local key="$1" value="$2" line tmp written=false

  case "$key" in
    *[!A-Za-z0-9_]* | '')
      echo "marker_set: invalid key '${key}'" >&2
      return 1
      ;;
  esac
  case "$value" in
    *$'\n'*)
      echo "marker_set: value for '${key}' contains a newline" >&2
      return 1
      ;;
  esac

  mkdir -p "$(dirname "${NF_INSTALL_MARKER}")"
  tmp="${NF_INSTALL_MARKER}.tmp.$$"
  : > "$tmp"

  if marker_exists; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      case "$line" in
        "${key}="*)
          printf '%s=%s\n' "$key" "$value" >> "$tmp"
          written=true
          ;;
        *)
          printf '%s\n' "$line" >> "$tmp"
          ;;
      esac
    done < "${NF_INSTALL_MARKER}"
  fi

  if [[ "$written" != true ]]; then
    printf '%s=%s\n' "$key" "$value" >> "$tmp"
  fi

  chmod 600 "$tmp"
  mv -f "$tmp" "${NF_INSTALL_MARKER}"
}

marker_unset() {
  local key="$1" line tmp

  marker_exists || return 0

  tmp="${NF_INSTALL_MARKER}.tmp.$$"
  : > "$tmp"

  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      "${key}="*) ;;
      *) printf '%s\n' "$line" >> "$tmp" ;;
    esac
  done < "${NF_INSTALL_MARKER}"

  chmod 600 "$tmp"
  mv -f "$tmp" "${NF_INSTALL_MARKER}"
}

marker_record_install() {
  local version="${1:-${NF_FRAMEWORK_VERSION}}"

  marker_set "framework_version" "$version"
  marker_set "installed_at" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
}

installed_version() {
  marker_get "framework_version"
}

# ─── Install fingerprint ────────────────────────────────────────────────────

nf_component_paths() {
  local novels="${1:-${NF_NOVELS_DIR:-${HOME}/novels}}"

  printf '%s\n' \
    "${novels}/.novel-forge/watcher.sh" \
    "${novels}/.opencode/skills" \
    "${novels}/AGENTS.md" \
    "${novels}/opencode.json" \
    "${HOME}/.local/bin/novel-forge-watcher"
}

installed_component_count() {
  local novels="${1:-${NF_NOVELS_DIR:-${HOME}/novels}}"
  local path count=0

  while IFS= read -r path; do
    [[ -e "$path" ]] && count=$((count + 1))
  done <<< "$(nf_component_paths "$novels")"

  echo "$count"
}

total_component_count() {
  nf_component_paths "${1:-}" | grep -c .
}

missing_components() {
  local novels="${1:-${NF_NOVELS_DIR:-${HOME}/novels}}"
  local path

  while IFS= read -r path; do
    [[ -e "$path" ]] || printf '%s\n' "$path"
  done <<< "$(nf_component_paths "$novels")"
}

# ─── Install state ──────────────────────────────────────────────────────────
#
# Returns exactly one of: absent | legacy | partial | outdated | current | newer
#
# A pre-versioning install is complete but unmarked, which is indistinguishable
# from a partial install by marker alone. Component fingerprinting is what
# separates the two.

# shellcheck disable=SC2120  # novels dir is an optional override; default is the common case
# True when the marker carries proof that this framework created something
# outside the novels repository: a service account, a group, a state
# directory. Those keys are written while an install is still in progress,
# and they are the only evidence uninstall has that the artefact is ours to
# remove. A marker holding them is never merely corrupt.
marker_has_ownership_evidence() {
  marker_exists || return 1
  grep -q '^owned_' "${NF_INSTALL_MARKER}" 2> /dev/null
}

detect_install_state() {
  local novels="${1:-${NF_NOVELS_DIR:-${HOME}/novels}}"
  local present total recorded

  if marker_exists; then
    recorded="$(installed_version)" || recorded=""
    if [[ -z "$recorded" ]]; then
      # An install that provisioned an account and then failed leaves its
      # ownership tokens behind without ever recording a version. That is a
      # half-finished install, not an unreadable one, and repair is the
      # honest route out of it.
      if marker_has_ownership_evidence; then
        echo "partial"
        return 0
      fi
      echo "indeterminate"
      return 1
    fi
    case "$(version_compare "$recorded" "${NF_FRAMEWORK_VERSION}")" in
      1) echo "newer" ;;
      0) echo "current" ;;
      *) echo "outdated" ;;
    esac
    return 0
  fi

  present="$(installed_component_count "$novels")"
  total="$(total_component_count "$novels")"

  if ((present == 0)); then
    echo "absent"
  elif ((present == total)); then
    echo "legacy"
  else
    echo "partial"
  fi
}

effective_installed_version() {
  local state="$1"

  case "$state" in
    legacy)                     echo "${NF_PRE_MARKER_VERSION}" ;;
    outdated | current | newer) installed_version ;;
    *)                          return 1 ;;
  esac
}
