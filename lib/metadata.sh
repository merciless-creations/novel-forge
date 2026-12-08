#!/usr/bin/env bash
# metadata.sh — filesystem metadata baseline capture for novel-forge
# Sourced by tests. Do not execute directly.
#
# Requires: lib/platform.sh sourced first.
#
# Nothing in setup.sh or lib/migrations.sh calls into this library yet. It is
# the capture mechanism service-account-isolation's metadata-capture
# requirement depends on, built ahead of the ACL-grant and migration work
# that is meant to call it (Tasks 2.19 and 11.9-11.16), per this change's own
# task ordering: safe capture has to exist before anything mutates ownership
# or an ACL. A future wave wires nf_metadata_capture_tree (or
# nf_metadata_capture_paths) into the install and migration paths; until
# then this is exercised only by tests/test_metadata_baseline.bats.
#
# This file does NOT set -euo pipefail because it is sourced. Callers must
# set their own error handling.
#
# service-account-isolation requires every protected path's owning user,
# owning group, mode, and ACL to be captured before the first ownership or
# permission change this framework makes, so uninstall can restore exactly
# what was there rather than a fixed default. This library is that capture
# mechanism: a schema, a path encoding that round-trips an arbitrary path,
# and a write path that is atomic and that never follows a symlink.
#
# The baseline is a JSONL file, one captured path per line. Every write
# replaces the whole file by composing the new content first and renaming it
# over the original (the same write-new-then-rename shape as
# lib/ledger.sh's seal and lib/version.sh's install marker), so a reader
# never observes a line that was only half written. A path already present
# in the baseline is replaced, not duplicated, keyed on its encoded path and
# encoding together, which keeps repeated capture of the same path
# idempotent without a separate resume-state index.
#
# Capture never follows a symlink. A symlink is recorded as a symlink, with
# its own ownership and mode read via the lstat-based shims in
# lib/platform.sh, and a recursive tree capture (nf_metadata_capture_tree)
# walks with plain `find`, which never descends into a symlinked directory.
# An agent-writable staging area can contain a symlink the author never
# created; a capture that dereferenced it, or a recursive walk that followed
# it, would read or report on whatever that symlink points at instead of
# the staging tree it was asked to capture, which is the exact class of
# redirection this capability exists to close off before any later recursive
# ACL mutation goes near this content.
#
# Results are returned through NF_METADATA_* globals, never stdout, except
# for the read-only JSON value extractor used by tests and future
# restoration code, which is a pure function by nature.
#
# Failure reason codes recorded in NF_METADATA_FAIL_REASON:
#   path_unreadable        the path does not exist (and is not a symlink),
#                          or its owner, group, or mode could not be read
#   invalid_utf8_field     a captured field is not valid UTF-8 even after
#                          path encoding (defensive; should not occur)
#   baseline_write_failed  the atomic write-then-rename of the baseline
#                          file failed

# shellcheck disable=SC2034

NF_METADATA_SCHEMA_VERSION=1

NF_METADATA_FAIL_REASON=""
NF_METADATA_FAIL_DETAIL=""
NF_METADATA_CAPTURED_COUNT=0
NF_METADATA_SKIPPED_PATHS=""

# ─── Path Encoding ──────────────────────────────────────────────────────────
# A chapter filename can carry bytes that are not valid UTF-8. JSON strings
# cannot carry those bytes directly, so a path that is valid UTF-8 is stored
# as itself, and a path that is not is stored as its hex encoding instead,
# with path_encoding recording which happened. This mirrors the archive
# intake's own invalid-filename handling in lib/intake.sh rather than
# inventing a second convention for the same problem.

NF_METADATA_ENCODED_PATH=""
NF_METADATA_PATH_ENCODING=""

nf_metadata_hex_encode() {
  LC_ALL=C printf '%s' "$1" | od -An -tx1 | tr -d ' \n'
}

nf_metadata_hex_decode() {
  local hex="$1"
  local i byte out=""

  for ((i = 0; i < ${#hex}; i += 2)); do
    byte="${hex:i:2}"
    out="${out}\\x${byte}"
  done
  printf '%b' "$out"
}

nf_metadata_encode_path() {
  local path="$1"

  if nf_utf8_valid "$path"; then
    NF_METADATA_PATH_ENCODING="utf8"
    NF_METADATA_ENCODED_PATH="$path"
  else
    NF_METADATA_PATH_ENCODING="hex"
    NF_METADATA_ENCODED_PATH="$(nf_metadata_hex_encode "$path")" || return 1
  fi
}

nf_metadata_decode_path() {
  local encoded="$1"
  local encoding="$2"

  case "$encoding" in
    utf8) printf '%s' "$encoded" ;;
    hex) nf_metadata_hex_decode "$encoded" ;;
    *) return 1 ;;
  esac
}

# ─── JSON Record Format ─────────────────────────────────────────────────────

nf_metadata_json_escape() {
  local value="$1"

  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  value="${value//$'\n'/\\n}"
  value="${value//$'\r'/\\r}"
  value="${value//$'\t'/\\t}"
  printf '%s' "$value"
}

nf_metadata_json_value() {
  local line="$1"
  local key="$2"

  awk -v key="$key" -v line="$line" '
    BEGIN {
      marker = "\"" key "\":"
      start = index(line, marker)
      if (!start) exit 1
      rest = substr(line, start + length(marker))
      sub(/^[[:space:]]*/, "", rest)
      if (substr(rest, 1, 1) != "\"") exit 1
      rest = substr(rest, 2)
      escaped = 0
      for (i = 1; i <= length(rest); i++) {
        ch = substr(rest, i, 1)
        if (escaped) {
          if (ch == "n") printf "\n"
          else if (ch == "r") printf "\r"
          else if (ch == "t") printf "\t"
          else printf "%s", ch
          escaped = 0
        } else if (ch == "\\") {
          escaped = 1
        } else if (ch == "\"") {
          exit 0
        } else {
          printf "%s", ch
        }
      }
      exit 1
    }
  '
}

# One captured path's record, built from the path alone. Every field is
# read without dereferencing a symlink; see the file header for why.
NF_METADATA_ENTRY_JSON=""
NF_METADATA_ENTRY_KEY=""

nf_metadata_capture_entry() {
  local path="$1"
  local type owner_uid owner_gid owner_user owner_group mode acl_text field

  NF_METADATA_ENTRY_JSON=""
  NF_METADATA_ENTRY_KEY=""
  NF_METADATA_FAIL_REASON=""
  NF_METADATA_FAIL_DETAIL=""

  if [[ -L "$path" ]]; then
    type="symlink"
  elif [[ -d "$path" ]]; then
    type="directory"
  elif [[ -f "$path" ]]; then
    type="regular"
  elif [[ -e "$path" ]]; then
    type="other"
  else
    NF_METADATA_FAIL_REASON="path_unreadable"
    NF_METADATA_FAIL_DETAIL="${path} does not exist and is not a symlink"
    return 1
  fi

  owner_uid="$(nf_file_owner_uid "$path")" || {
    NF_METADATA_FAIL_REASON="path_unreadable"
    NF_METADATA_FAIL_DETAIL="could not read the owning user id of ${path}"
    return 1
  }
  owner_gid="$(nf_file_owner_gid "$path")" || {
    NF_METADATA_FAIL_REASON="path_unreadable"
    NF_METADATA_FAIL_DETAIL="could not read the owning group id of ${path}"
    return 1
  }
  owner_user="$(nf_file_owner_user "$path")" || owner_user=""
  owner_group="$(nf_file_owner_group "$path")" || owner_group=""
  mode="$(nf_file_mode "$path")" || {
    NF_METADATA_FAIL_REASON="path_unreadable"
    NF_METADATA_FAIL_DETAIL="could not read the mode of ${path}"
    return 1
  }

  # A symlink carries no ACL of its own on either platform; reading one
  # would mean resolving the link first, which this capture never does.
  acl_text=""
  if [[ "$type" != "symlink" ]]; then
    acl_text="$(nf_acl_text "$path")" || acl_text=""
  fi

  nf_metadata_encode_path "$path" || {
    NF_METADATA_FAIL_REASON="path_unreadable"
    NF_METADATA_FAIL_DETAIL="could not encode ${path}"
    return 1
  }

  for field in "$NF_METADATA_ENCODED_PATH" "$owner_user" "$owner_group" "$mode" "$acl_text"; do
    if ! nf_utf8_valid "$field"; then
      NF_METADATA_FAIL_REASON="invalid_utf8_field"
      NF_METADATA_FAIL_DETAIL="a captured field for ${path} is not valid UTF-8"
      return 1
    fi
  done

  NF_METADATA_ENTRY_KEY="$(printf '%s\x1f%s' "$NF_METADATA_PATH_ENCODING" "$NF_METADATA_ENCODED_PATH")"
  NF_METADATA_ENTRY_JSON="{\"schema\":${NF_METADATA_SCHEMA_VERSION},\"path\":\"$(nf_metadata_json_escape "$NF_METADATA_ENCODED_PATH")\",\"path_encoding\":\"${NF_METADATA_PATH_ENCODING}\",\"type\":\"${type}\",\"owner_uid\":\"$(nf_metadata_json_escape "$owner_uid")\",\"owner_user\":\"$(nf_metadata_json_escape "$owner_user")\",\"owner_gid\":\"$(nf_metadata_json_escape "$owner_gid")\",\"owner_group\":\"$(nf_metadata_json_escape "$owner_group")\",\"mode\":\"$(nf_metadata_json_escape "$mode")\",\"acl\":\"$(nf_metadata_json_escape "$acl_text")\",\"captured_at\":\"$(date -u '+%Y-%m-%dT%H:%M:%SZ')\"}"
}

# Parses one baseline line back into NF_METADATA_READ_* globals. This is the
# read side of the on-disk format: a format this library cannot parse back
# is not a format, and the capture tests below rely on it to prove the
# round trip rather than inspecting raw JSON text.
NF_METADATA_READ_PATH=""
NF_METADATA_READ_PATH_ENCODING=""
NF_METADATA_READ_DECODED_PATH=""
NF_METADATA_READ_TYPE=""
NF_METADATA_READ_OWNER_UID=""
NF_METADATA_READ_OWNER_USER=""
NF_METADATA_READ_OWNER_GID=""
NF_METADATA_READ_OWNER_GROUP=""
NF_METADATA_READ_MODE=""
NF_METADATA_READ_ACL=""
NF_METADATA_READ_CAPTURED_AT=""

nf_metadata_read_entry() {
  local line="$1"

  NF_METADATA_READ_PATH="$(nf_metadata_json_value "$line" path)" || return 1
  NF_METADATA_READ_PATH_ENCODING="$(nf_metadata_json_value "$line" path_encoding)" || return 1
  NF_METADATA_READ_DECODED_PATH="$(nf_metadata_decode_path "$NF_METADATA_READ_PATH" "$NF_METADATA_READ_PATH_ENCODING")" || return 1
  NF_METADATA_READ_TYPE="$(nf_metadata_json_value "$line" type)" || return 1
  NF_METADATA_READ_OWNER_UID="$(nf_metadata_json_value "$line" owner_uid)" || return 1
  NF_METADATA_READ_OWNER_USER="$(nf_metadata_json_value "$line" owner_user)"
  NF_METADATA_READ_OWNER_GID="$(nf_metadata_json_value "$line" owner_gid)" || return 1
  NF_METADATA_READ_OWNER_GROUP="$(nf_metadata_json_value "$line" owner_group)"
  NF_METADATA_READ_MODE="$(nf_metadata_json_value "$line" mode)" || return 1
  NF_METADATA_READ_ACL="$(nf_metadata_json_value "$line" acl)"
  NF_METADATA_READ_CAPTURED_AT="$(nf_metadata_json_value "$line" captured_at)"
}

# ─── Atomic, Merging Write ──────────────────────────────────────────────────

nf_metadata_atomic_write() {
  local baseline_file="$1"
  local content="$2"
  local tmp

  mkdir -p "$(dirname "$baseline_file")" || return 1
  tmp="${baseline_file}.tmp.$$"
  printf '%s' "$content" > "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  chmod 600 "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  mv -f "$tmp" "$baseline_file"
}

# Merges newly captured lines into the existing baseline, replacing any
# existing record whose key matches a newly captured one, and writes the
# result in a single write-new-then-rename so a reader never sees a file
# that reflects only part of this merge.
nf_metadata_commit() {
  local baseline_file="$1"
  local new_lines="$2"
  local new_keys="$3"
  local content="" old_line old_key

  if [[ -f "$baseline_file" ]]; then
    while IFS= read -r old_line; do
      [[ -n "$old_line" ]] || continue
      old_key="$(nf_metadata_json_value "$old_line" path_encoding)$(printf '\x1f')$(nf_metadata_json_value "$old_line" path)"
      if ! grep -qxF "$old_key" <<< "$new_keys"; then
        content="${content}${old_line}"$'\n'
      fi
    done < "$baseline_file"
  fi
  content="${content}${new_lines}"

  nf_metadata_atomic_write "$baseline_file" "$content" || {
    NF_METADATA_FAIL_REASON="baseline_write_failed"
    NF_METADATA_FAIL_DETAIL="could not write ${baseline_file}"
    return 1
  }
}

# ─── Capture Drivers ─────────────────────────────────────────────────────────

# Captures an explicit list of paths into baseline_file. Every path that
# fails to capture is recorded in NF_METADATA_SKIPPED_PATHS and the overall
# call reports failure, but every path that did capture is still committed —
# a partial, honest baseline beats none, and this mirrors how the rest of
# this framework treats a batch of independent units of work.
nf_metadata_capture_paths() {
  local baseline_file="$1"
  shift
  local path new_lines="" new_keys="" failed=0

  NF_METADATA_FAIL_REASON=""
  NF_METADATA_FAIL_DETAIL=""
  NF_METADATA_CAPTURED_COUNT=0
  NF_METADATA_SKIPPED_PATHS=""

  for path in "$@"; do
    if nf_metadata_capture_entry "$path"; then
      new_lines="${new_lines}${NF_METADATA_ENTRY_JSON}"$'\n'
      new_keys="${new_keys}${NF_METADATA_ENTRY_KEY}"$'\n'
      NF_METADATA_CAPTURED_COUNT=$((NF_METADATA_CAPTURED_COUNT + 1))
    else
      NF_METADATA_SKIPPED_PATHS="${NF_METADATA_SKIPPED_PATHS}${path}: ${NF_METADATA_FAIL_DETAIL}"$'\n'
      failed=1
    fi
  done

  if [[ -n "$new_lines" ]]; then
    nf_metadata_commit "$baseline_file" "$new_lines" "$new_keys" || failed=1
  fi

  [[ $failed -eq 0 ]]
}

# Captures every path under root_dir, root_dir itself included, using a
# physical (non-dereferencing) walk: plain `find` never descends into a
# symlinked directory, so a symlink planted anywhere in the tree is recorded
# as the symlink it is and nothing beneath whatever it points at is ever
# read, listed, or captured.
nf_metadata_capture_tree() {
  local baseline_file="$1"
  local root_dir="$2"
  local path new_lines="" new_keys="" failed=0

  NF_METADATA_FAIL_REASON=""
  NF_METADATA_FAIL_DETAIL=""
  NF_METADATA_CAPTURED_COUNT=0
  NF_METADATA_SKIPPED_PATHS=""

  if [[ ! -e "$root_dir" && ! -L "$root_dir" ]]; then
    NF_METADATA_FAIL_REASON="path_unreadable"
    NF_METADATA_FAIL_DETAIL="${root_dir} does not exist"
    return 1
  fi

  while IFS= read -r -d '' path; do
    if nf_metadata_capture_entry "$path"; then
      new_lines="${new_lines}${NF_METADATA_ENTRY_JSON}"$'\n'
      new_keys="${new_keys}${NF_METADATA_ENTRY_KEY}"$'\n'
      NF_METADATA_CAPTURED_COUNT=$((NF_METADATA_CAPTURED_COUNT + 1))
    else
      NF_METADATA_SKIPPED_PATHS="${NF_METADATA_SKIPPED_PATHS}${path}: ${NF_METADATA_FAIL_DETAIL}"$'\n'
      failed=1
    fi
  done < <(find "$root_dir" -print0)

  if [[ -n "$new_lines" ]]; then
    nf_metadata_commit "$baseline_file" "$new_lines" "$new_keys" || failed=1
  fi

  [[ $failed -eq 0 ]]
}
