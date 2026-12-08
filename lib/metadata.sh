#!/usr/bin/env bash
# metadata.sh — filesystem metadata baseline capture for novel-forge
# Sourced by tests. Do not execute directly.
#
# Requires: lib/platform.sh sourced first.
#
# setup.sh captures the fresh-install baseline through this library before
# applying any ACL. The migration conversion steps (Tasks 11.9-11.16) are
# still to come and will capture in resume mode, which is why resume state
# exists before anything needs it: safe capture has to be in place before
# anything mutates ownership or an ACL.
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
# encoding together, so a deliberate re-capture of a path leaves one record
# rather than two. A resumed capture skips such a path instead; the
# integrity and resume section below says why the difference matters.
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
#   baseline_missing       integrity was checked on a baseline that is not
#                          there
#   seal_missing           the baseline has no integrity record beside it
#   seal_unreadable        the integrity record is missing a field
#   baseline_truncated     the baseline's size or record count disagrees
#                          with its integrity record
#   baseline_corrupted     the baseline's digest disagrees with its
#                          integrity record
#   baseline_schema_unsupported
#                          a record was written by a newer framework than
#                          this one and is refused rather than misread
#   baseline_schema_unknown
#                          no rule brings a record's schema forward to the
#                          current one

# shellcheck disable=SC2034

NF_METADATA_SCHEMA_VERSION=1

NF_METADATA_FAIL_REASON=""
NF_METADATA_FAIL_DETAIL=""
NF_METADATA_CAPTURED_COUNT=0
NF_METADATA_RESUMED_COUNT=0
NF_METADATA_SKIPPED_PATHS=""

# Set to "resume" to continue an interrupted capture: a path already in the
# baseline is left exactly as recorded. The default replaces it.
NF_METADATA_CAPTURE_MODE="${NF_METADATA_CAPTURE_MODE:-replace}"

# A tree capture commits every this many entries so an interruption costs at
# most one batch rather than the whole walk.
NF_METADATA_COMMIT_BATCH="${NF_METADATA_COMMIT_BATCH:-200}"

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
# ─── Record Schema Compatibility ────────────────────────────────────────────
# Restoration reads a baseline that an older framework version may have
# written, and must never guess at a record it does not fully understand: a
# missing field would restore the wrong owner or the wrong mode on a path in
# the author's repository, which is worse than refusing.
#
# So every record carries its schema, a record newer than this framework
# understands is refused rather than read with its unknown fields dropped,
# and a record older than current is brought forward by an explicit rule
# before anything reads a field out of it.
#
# The 0 -> 1 rule below is for a shape this framework never released. It is
# here because a migration mechanism that has never run is a mechanism
# nobody has tested, and the first time this dispatch matters an author's
# only baseline is already on disk and their repository is already half
# converted. Carrying one exercised predecessor costs a few lines; finding
# out the dispatch was broken at that moment costs the restoration.

NF_METADATA_UPGRADED_ENTRY=""

# Schema 0: numeric owner ids only, before resolved owner_user/owner_group
# names were recorded alongside them. The names are filled in empty rather
# than resolved from the ids, because restoration restores by numeric id and
# an account present at capture time may be gone by the time an old baseline
# is read: empty is exactly what the capture itself records when a name will
# not resolve, so an upgraded record says no more than it knows.
nf_metadata_upgrade_entry_0_to_1() {
  local line="$1"

  NF_METADATA_UPGRADED_ENTRY="$(
    printf '%s' "$line" | awk '
      {
        sub(/"schema":0/, "\"schema\":1")
        sub(/\}$/, ",\"owner_user\":\"\",\"owner_group\":\"\"}")
        print
      }
    '
  )"
  [[ -n "$NF_METADATA_UPGRADED_ENTRY" ]]
}

# schema is the one numeric field in a record, so the string extractor the
# rest of this library uses returns nothing for it. Reading it with that
# extractor and defaulting the empty result to 0 would send every current
# record down the oldest upgrade rule.
nf_metadata_entry_schema() {
  printf '%s' "$1" | sed -n 's/.*"schema"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p'
}

nf_metadata_upgrade_entry() {
  local line="$1"
  local schema

  NF_METADATA_UPGRADED_ENTRY=""
  schema="$(nf_metadata_entry_schema "$line")"

  if [[ -z "$schema" ]]; then
    NF_METADATA_FAIL_REASON="baseline_schema_unknown"
    NF_METADATA_FAIL_DETAIL="a record carries no readable schema"
    return 1
  fi

  case "$schema" in
    "$NF_METADATA_SCHEMA_VERSION")
      NF_METADATA_UPGRADED_ENTRY="$line"
      return 0
      ;;
    0)
      nf_metadata_upgrade_entry_0_to_1 "$line" || {
        NF_METADATA_FAIL_REASON="baseline_schema_unknown"
        NF_METADATA_FAIL_DETAIL="could not bring a schema 0 record forward"
        return 1
      }
      return 0
      ;;
  esac

  if [[ "$schema" =~ ^[0-9]+$ ]] && [[ $((10#$schema)) -gt $((10#$NF_METADATA_SCHEMA_VERSION)) ]]; then
    NF_METADATA_FAIL_REASON="baseline_schema_unsupported"
    NF_METADATA_FAIL_DETAIL="record schema ${schema} was written by a newer Novel Forge than this one, which understands schema ${NF_METADATA_SCHEMA_VERSION}"
    return 1
  fi

  NF_METADATA_FAIL_REASON="baseline_schema_unknown"
  NF_METADATA_FAIL_DETAIL="no rule brings record schema ${schema} forward to ${NF_METADATA_SCHEMA_VERSION}"
  return 1
}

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

  nf_metadata_upgrade_entry "$line" || return 1
  line="$NF_METADATA_UPGRADED_ENTRY"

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

# ─── Integrity And Resume State ─────────────────────────────────────────────
# Restoration rewrites ownership and ACLs across the author's repository
# from this file. A baseline that lost its tail is the dangerous case: it
# still parses, every line in it is valid, and restoring from it leaves
# every path past the truncation point carrying framework-applied ownership
# with no record of what it had before. So the seal records the size, the
# digest and the entry count, and restoration refuses a baseline that does
# not match rather than restoring the part it can see.
#
# The seal sits beside the baseline and carries no secret, so a process
# running as the author can rewrite both. This is detection of loss and
# corruption, not protection against someone who means it.
#
# `complete` is the resume state. A capture that is interrupted leaves the
# seal saying false, and the next run continues from what is already
# recorded instead of starting over. Starting over is not harmless here:
# by then some paths may already carry the ACLs this framework applied, and
# re-capturing one would write the converted state into the baseline as if
# it were the original. A resumed capture therefore skips a path already
# recorded; only an explicit re-capture replaces one.

nf_metadata_seal_path() {
  printf '%s.seal' "$1"
}

nf_metadata_seal_field() {
  local seal="$1" key="$2"
  [[ -f "$seal" ]] || return 1
  awk -F= -v k="$key" '$1 == k { sub(/^[^=]*=/, ""); print; found = 1 } END { exit !found }' "$seal"
}

nf_metadata_write_seal() {
  local baseline_file="$1"
  local complete="$2"
  local seal tmp bytes digest entries

  seal="$(nf_metadata_seal_path "$baseline_file")"
  bytes="$(nf_file_size "$baseline_file")" || return 1
  digest="$(nf_sha256 "$baseline_file")" || return 1
  entries="$(grep -c '^.' "$baseline_file")" || entries=0

  tmp="${seal}.tmp.$$"
  {
    printf 'schema=%s\n' "$NF_METADATA_SCHEMA_VERSION"
    printf 'entries=%s\n' "$entries"
    printf 'bytes=%s\n' "$bytes"
    printf 'sha256=%s\n' "$digest"
    printf 'complete=%s\n' "$complete"
  } > "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  chmod 600 "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  mv -f "$tmp" "$seal"
}

nf_metadata_verify_integrity() {
  local baseline_file="$1"
  local seal bytes digest entries actual_bytes actual_digest actual_entries

  NF_METADATA_FAIL_REASON=""
  NF_METADATA_FAIL_DETAIL=""

  if [[ ! -f "$baseline_file" ]]; then
    NF_METADATA_FAIL_REASON="baseline_missing"
    NF_METADATA_FAIL_DETAIL="${baseline_file} does not exist"
    return 1
  fi

  seal="$(nf_metadata_seal_path "$baseline_file")"
  if [[ ! -f "$seal" ]]; then
    NF_METADATA_FAIL_REASON="seal_missing"
    NF_METADATA_FAIL_DETAIL="${baseline_file} has no integrity record beside it"
    return 1
  fi

  bytes="$(nf_metadata_seal_field "$seal" bytes)" || bytes=""
  digest="$(nf_metadata_seal_field "$seal" sha256)" || digest=""
  entries="$(nf_metadata_seal_field "$seal" entries)" || entries=""
  if [[ -z "$bytes" || -z "$digest" || -z "$entries" ]]; then
    NF_METADATA_FAIL_REASON="seal_unreadable"
    NF_METADATA_FAIL_DETAIL="the integrity record beside ${baseline_file} is missing a field"
    return 1
  fi

  actual_bytes="$(nf_file_size "$baseline_file")" || actual_bytes=""
  if [[ "$actual_bytes" != "$bytes" ]]; then
    NF_METADATA_FAIL_REASON="baseline_truncated"
    NF_METADATA_FAIL_DETAIL="${baseline_file} is ${actual_bytes} bytes; the integrity record says ${bytes}"
    return 1
  fi

  actual_entries="$(grep -c '^.' "$baseline_file")" || actual_entries=0
  if [[ "$actual_entries" != "$entries" ]]; then
    NF_METADATA_FAIL_REASON="baseline_truncated"
    NF_METADATA_FAIL_DETAIL="${baseline_file} holds ${actual_entries} records; the integrity record says ${entries}"
    return 1
  fi

  actual_digest="$(nf_sha256 "$baseline_file")" || actual_digest=""
  if [[ "$actual_digest" != "$digest" ]]; then
    NF_METADATA_FAIL_REASON="baseline_corrupted"
    NF_METADATA_FAIL_DETAIL="${baseline_file} does not match the digest in its integrity record"
    return 1
  fi
}

nf_metadata_capture_is_complete() {
  local seal
  seal="$(nf_metadata_seal_path "$1")"
  [[ "$(nf_metadata_seal_field "$seal" complete 2> /dev/null)" == "true" ]]
}

# Keyed on encoding and encoded path together, matching the merge key, so a
# path whose name is not valid UTF-8 is matched by its hex form rather than
# by bytes JSON cannot carry.
nf_metadata_baseline_has_path() {
  local baseline_file="$1" path="$2"
  local key

  [[ -f "$baseline_file" ]] || return 1
  nf_metadata_encode_path "$path" || return 1
  key="$(printf '"path":"%s","path_encoding":"%s"' \
    "$(nf_metadata_json_escape "$NF_METADATA_ENCODED_PATH")" "$NF_METADATA_PATH_ENCODING")"
  grep -qF -- "$key" "$baseline_file"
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
  local mode="${NF_METADATA_CAPTURE_MODE:-replace}"
  local path new_lines="" new_keys="" failed=0

  NF_METADATA_FAIL_REASON=""
  NF_METADATA_FAIL_DETAIL=""
  NF_METADATA_CAPTURED_COUNT=0
  NF_METADATA_RESUMED_COUNT=0
  NF_METADATA_SKIPPED_PATHS=""

  for path in "$@"; do
    if [[ "$mode" == "resume" ]] && nf_metadata_baseline_has_path "$baseline_file" "$path"; then
      NF_METADATA_RESUMED_COUNT=$((NF_METADATA_RESUMED_COUNT + 1))
      continue
    fi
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

  nf_metadata_write_seal "$baseline_file" true || failed=1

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
  local mode="${NF_METADATA_CAPTURE_MODE:-replace}"
  local path new_lines="" new_keys="" failed=0 batch=0

  NF_METADATA_FAIL_REASON=""
  NF_METADATA_FAIL_DETAIL=""
  NF_METADATA_CAPTURED_COUNT=0
  NF_METADATA_RESUMED_COUNT=0
  NF_METADATA_SKIPPED_PATHS=""

  if [[ ! -e "$root_dir" && ! -L "$root_dir" ]]; then
    NF_METADATA_FAIL_REASON="path_unreadable"
    NF_METADATA_FAIL_DETAIL="${root_dir} does not exist"
    return 1
  fi

  if [[ -f "$baseline_file" ]]; then
    nf_metadata_write_seal "$baseline_file" false || return 1
  fi

  while IFS= read -r -d '' path; do
    if [[ "$mode" == "resume" ]] && nf_metadata_baseline_has_path "$baseline_file" "$path"; then
      NF_METADATA_RESUMED_COUNT=$((NF_METADATA_RESUMED_COUNT + 1))
      continue
    fi
    if nf_metadata_capture_entry "$path"; then
      new_lines="${new_lines}${NF_METADATA_ENTRY_JSON}"$'\n'
      new_keys="${new_keys}${NF_METADATA_ENTRY_KEY}"$'\n'
      NF_METADATA_CAPTURED_COUNT=$((NF_METADATA_CAPTURED_COUNT + 1))
      batch=$((batch + 1))
    else
      NF_METADATA_SKIPPED_PATHS="${NF_METADATA_SKIPPED_PATHS}${path}: ${NF_METADATA_FAIL_DETAIL}"$'\n'
      failed=1
    fi
    if [[ $batch -ge $NF_METADATA_COMMIT_BATCH ]]; then
      nf_metadata_commit "$baseline_file" "$new_lines" "$new_keys" || failed=1
      nf_metadata_write_seal "$baseline_file" false || failed=1
      new_lines=""
      new_keys=""
      batch=0
    fi
  done < <(find "$root_dir" -print0)

  if [[ -n "$new_lines" ]]; then
    nf_metadata_commit "$baseline_file" "$new_lines" "$new_keys" || failed=1
  fi

  nf_metadata_write_seal "$baseline_file" true || failed=1

  [[ $failed -eq 0 ]]
}
