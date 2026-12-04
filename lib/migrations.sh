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
)

migrate_0_2_0_adopt_install_marker() {
  local novels="${NF_NOVELS_DIR:-${HOME}/novels}"

  marker_set "novels_dir" "$novels" || return 1
  marker_set "adopted_from" "${NF_PRE_MARKER_VERSION}" || return 1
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
