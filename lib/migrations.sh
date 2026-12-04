#!/usr/bin/env bash
# migrations.sh — ordered upgrade steps between framework versions
# Sourced by other scripts. Do not execute directly. Requires version.sh.
#
# NOTE: This file does NOT set -euo pipefail because it is sourced.
# Callers must set their own error handling.

# Each entry is "<target-version>:<function>", ordered oldest first. A migration
# runs when the installed version is older than its target version. Every
# migration must be safe to run twice: an upgrade interrupted partway through
# resumes by re-running the step that did not record completion.
NF_MIGRATIONS=(
  "0.2.0:migrate_0_2_0_adopt_install_marker"
  "0.3.0:migrate_0_3_0_transactional_inbox"
  "0.4.0:migrate_0_4_0_deploy_every_skill"
)

migrate_0_2_0_adopt_install_marker() {
  local novels="${NF_NOVELS_DIR:-${HOME}/novels}"

  marker_set "novels_dir" "$novels" || return 1
  marker_set "adopted_from" "${NF_PRE_MARKER_VERSION}" || return 1
}

# Before transactional intake, the watcher extracted every archive straight
# into .inbox/<name>/, where <name> came from the dropped filename. The new
# layout reserves .inbox/tmp, .inbox/ready and .inbox/quarantine, so any other
# directory at that level is unprocessed work the old watcher left behind.
migrate_0_3_0_transactional_inbox() {
  local novels="${NF_NOVELS_DIR:-${HOME}/novels}"
  local inbox="${novels}/.inbox"
  local had_dotglob=0
  local candidates=()
  local entry name

  command -v nf_new_job_id > /dev/null 2>&1 || {
    echo "migrate_0_3_0: platform.sh is not loaded" >&2
    return 1
  }
  command -v nf_write_manifest > /dev/null 2>&1 || {
    echo "migrate_0_3_0: intake.sh is not loaded" >&2
    return 1
  }

  [[ -d "$inbox" ]] || return 0

  mkdir -p "${inbox}/tmp" "${inbox}/ready" "${inbox}/quarantine" \
    "${NF_ARCHIVE_DIR:-${HOME}/.local/share/novel-forge/archive}" || return 1

  # The old watcher derived directory names from filenames, so a drop named
  # ".notes.zip" left a hidden directory behind. Collect the list before
  # touching anything so the glob setting is restored on every exit path.
  shopt -q dotglob && had_dotglob=1
  shopt -s dotglob
  for entry in "${inbox}"/*/; do
    [[ -d "$entry" ]] || continue
    name="$(basename "$entry")"
    case "$name" in
      tmp | ready | quarantine) continue ;;
    esac
    candidates+=("$name")
  done
  [[ $had_dotglob -eq 1 ]] || shopt -u dotglob

  for name in ${candidates[@]+"${candidates[@]}"}; do
    migrate_inbox_dir_to_job "$inbox" "$name" || return 1
  done
}

# nf_write_manifest reads its fields from the NF_* globals set below. That data
# flow crosses into intake.sh, where the linter cannot follow it.
# shellcheck disable=SC2034
migrate_inbox_dir_to_job() {
  local inbox="$1"
  local name="$2"
  local job tmp_job entries

  job="$(nf_new_job_id)" || return 1
  tmp_job="${inbox}/tmp/${job}"

  mkdir -p "$tmp_job" || return 1

  # A single rename puts the old directory where content belongs. Nothing is
  # copied and nothing is removed, so an interruption leaves either the
  # original directory or a complete job, never a half-migrated one.
  mv "${inbox}/${name}" "${tmp_job}/content" || return 1

  entries="$(cd "${tmp_job}/content" && find . -type f | sed 's|^\./||')"

  NF_JOB_ID="$job"
  # The old layout kept no copy of the dropped file, so there is no checksum
  # and no archived source to record. Its directory name was the filename with
  # the extension stripped, which is the only provenance that survived.
  NF_SOURCE_FILENAME="$name"
  NF_SOURCE_SHA256=""
  NF_ARCHIVED_PATH=""
  NF_DUPLICATE_OF=""
  NF_ACCEPTED_AT="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

  nf_write_manifest "$tmp_job" "migrated" "pre_transactional_inbox" "$entries" || return 1

  mv "$tmp_job" "${inbox}/ready/${job}" || return 1
}

# ─── Dispatcher ─────────────────────────────────────────────────────────────

# How many migrations the last run_migrations call actually applied. Callers
# read this to distinguish "upgraded" from "nothing to do" instead of claiming
# success for a run that did no work.
NF_MIGRATIONS_APPLIED=0

pending_migrations() {
  local from="$1"
  local entry version

  for entry in ${NF_MIGRATIONS[@]+"${NF_MIGRATIONS[@]}"}; do
    version="${entry%%:*}"
    if [[ "$(version_compare "$version" "$from")" == "1" ]]; then
      printf '%s\n' "$entry"
    fi
  done
}

run_migrations() {
  local from="$1"
  local plan=()
  local entry version fn
  local applied="" halted="" reason="" unapplied=""
  local i j total

  NF_MIGRATIONS_APPLIED=0

  while IFS= read -r entry; do
    [[ -n "$entry" ]] || continue
    plan+=("$entry")
  done <<< "$(pending_migrations "$from")"

  total=${#plan[@]}

  for ((i = 0; i < total; i++)); do
    entry="${plan[$i]}"
    version="${entry%%:*}"
    fn="${entry#*:}"

    if ! command -v "$fn" > /dev/null 2>&1; then
      halted="$fn"
      reason="is not defined"
      break
    fi

    if ! "$fn"; then
      halted="$fn"
      reason="failed"
      marker_set "failed_migration" "$fn"
      break
    fi

    marker_set "framework_version" "$version"
    marker_set "last_migration" "$fn"
    applied="${applied}${applied:+ }${fn}"
    NF_MIGRATIONS_APPLIED=$((NF_MIGRATIONS_APPLIED + 1))
  done

  if [[ -n "$halted" ]]; then
    unapplied="$halted"
    for ((j = i + 1; j < total; j++)); do
      unapplied="${unapplied} ${plan[$j]#*:}"
    done
    echo "run_migrations: migration '${halted}' ${reason}; stopping before later steps" >&2
    echo "run_migrations: applied: ${applied:-none}" >&2
    echo "run_migrations: not applied: ${unapplied}" >&2
    return 1
  fi

  marker_set "framework_version" "${NF_FRAMEWORK_VERSION}"
}

upgrade_install() {
  local state="$1"
  local from

  case "$state" in
    newer)
      echo "upgrade_install: installed version is newer than this installer; refusing to downgrade" >&2
      return 1
      ;;
    partial)
      echo "upgrade_install: installation is incomplete; repair it before upgrading" >&2
      return 1
      ;;
    absent | indeterminate)
      echo "upgrade_install: no upgradable installation detected (state: ${state})" >&2
      return 1
      ;;
  esac

  from="$(effective_installed_version "$state")" || return 1
  run_migrations "$from"
}

# Installs made before this version received four of the seven skills, because
# deployment used a hardcoded list. Re-running deployment is the fix: it is
# idempotent, it backs up anything the author edited, and it now enumerates the
# payload rather than naming files.
migrate_0_4_0_deploy_every_skill() {
  local novels="${NF_NOVELS_DIR:-${HOME}/novels}"
  local payload="${NF_PAYLOAD_DIR:-}"

  command -v nf_deploy_skills > /dev/null 2>&1 || {
    echo "migrate_0_4_0: deploy.sh is not loaded" >&2
    return 1
  }

  if [[ -z "$payload" || ! -d "${payload}/skills" ]]; then
    echo "migrate_0_4_0: no payload directory at '${payload}/skills'" >&2
    return 1
  fi

  [[ -d "$novels" ]] || return 0

  nf_deploy_reset
  nf_deploy_file "${payload}/AGENTS.md" "$novels" "AGENTS.md" || return 1
  nf_deploy_file "${payload}/AI Prompt.md" "$novels" "AI Prompt.md" || return 1
  nf_deploy_skills "$payload" "$novels" > /dev/null || return 1
}
