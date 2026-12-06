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
  "0.5.0:migrate_0_5_0_trim_mcp_provisioning"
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

migrate_remove_mem0_credential() {
  local file="$1"

  [[ -f "$file" ]] || return 0
  if grep -qE '^(export )?MEM0_API_KEY=' "$file"; then
    sed_i '/^export MEM0_API_KEY=/d' "$file" || return 1
    sed_i '/^MEM0_API_KEY=/d' "$file" || return 1
    printf 'removed\n'
  fi
}

migrate_remove_mem0_config() {
  local config="$1"
  local tmp

  [[ -f "$config" ]] || return 0
  if ! jq -e . "$config" > /dev/null 2>&1; then
    log_error "Cannot remove Mem0 from invalid JSON at ${config}."
    return 1
  fi
  if ! jq -e '.mcp | type == "object" and has("mem0")' "$config" > /dev/null; then
    return 0
  fi

  tmp="${config}.mem0-removal.$$"
  jq 'del(.mcp.mem0)' "$config" > "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  cp "$tmp" "$config" || {
    rm -f "$tmp"
    return 1
  }
  rm -f "$tmp"
  printf 'removed\n'
}

migrate_0_5_0_remove_mem0() {
  local novels="${NF_NOVELS_DIR:-${HOME}/novels}"
  local removed=false
  local result

  if [[ -e "${HOME}/.local/bin/mem0-mcp-server" ]]; then
    rm -f "${HOME}/.local/bin/mem0-mcp-server" || return 1
    removed=true
  fi
  result="$(migrate_remove_mem0_config "${novels}/opencode.json")" || return 1
  if [[ "$result" == removed ]]; then
    removed=true
  fi
  result="$(migrate_remove_mem0_credential "${NF_SHELL_CONFIG}")" || return 1
  if [[ "$result" == removed ]]; then
    removed=true
  fi
  result="$(migrate_remove_mem0_credential "${HOME}/.config/novel-forge/env")" || return 1
  if [[ "$result" == removed ]]; then
    removed=true
  fi

  if [[ "$removed" == true ]]; then
    log_info "Removed Mem0 binary, configuration, and stored credential because nothing in Novel Forge called it."
  fi
}

migrate_falkordb_container() {
  local container

  container="$(docker ps -aq --filter "label=${NF_FALKORDB_LABEL}" | awk 'NR == 1 { print; exit }')"
  if [[ -z "$container" ]]; then
    container="$(docker ps -aq --filter 'name=^/falkordb$' | awk 'NR == 1 { print; exit }')"
  fi
  printf '%s\n' "$container"
}

migrate_0_5_0_rebind_falkordb() {
  local container host_ip labeled
  local mount_type volume_name mount_source mount_spec
  local old_name backup_name new_container
  local snapshot seed_name

  [[ -n "${NF_FALKORDB_IMAGE:-}" ]] || return 0
  command -v docker > /dev/null 2>&1 || return 0

  container="$(migrate_falkordb_container)" || return 1
  [[ -n "$container" ]] || return 0

  host_ip="$(docker inspect --format '{{(index (index .HostConfig.PortBindings "6379/tcp") 0).HostIp}}' "$container")" || return 1
  labeled="$(docker inspect --format '{{index .Config.Labels "com.novel-forge.component"}}' "$container")" || return 1
  if [[ "$host_ip" == "127.0.0.1" && "$labeled" == "falkordb" ]]; then
    return 0
  fi

  mount_type="$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/var/lib/falkordb/data"}}{{.Type}}{{end}}{{end}}' "$container")" || return 1
  volume_name="$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/var/lib/falkordb/data"}}{{.Name}}{{end}}{{end}}' "$container")" || return 1
  mount_source="$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/var/lib/falkordb/data"}}{{.Source}}{{end}}{{end}}' "$container")" || return 1

  case "$mount_type" in
    volume)
      [[ -n "$volume_name" ]] || return 1
      mount_spec="source=${volume_name},target=/var/lib/falkordb/data"
      ;;
    bind)
      [[ -n "$mount_source" ]] || return 1
      mount_spec="type=bind,source=${mount_source},target=/var/lib/falkordb/data"
      ;;
    *)
      snapshot="${NF_CONFIG_DIR:?}/migrations/falkordb-0.5.0.$$"
      volume_name="novel-forge-falkordb-data"
      seed_name="novel-forge-falkordb-seed-$$"
      mkdir -p "$snapshot" || return 1
      docker cp "${container}:/var/lib/falkordb/data/." "$snapshot" || return 1
      docker volume create "$volume_name" > /dev/null || return 1
      docker create \
        --name "$seed_name" \
        --mount "source=${volume_name},target=/var/lib/falkordb/data" \
        "${NF_FALKORDB_IMAGE}" > /dev/null || return 1
      if ! docker cp "${snapshot}/." "${seed_name}:/var/lib/falkordb/data"; then
        docker rm "$seed_name" > /dev/null || true
        return 1
      fi
      docker rm "$seed_name" > /dev/null || return 1
      rm -rf -- "$snapshot"
      mount_spec="source=${volume_name},target=/var/lib/falkordb/data"
      ;;
  esac

  old_name="$(docker inspect --format '{{.Name}}' "$container")" || return 1
  old_name="${old_name#/}"
  backup_name="${old_name}-pre-0-5-0"

  docker stop "$container" > /dev/null || return 1
  docker rename "$container" "$backup_name" || {
    docker start "$container" > /dev/null || true
    return 1
  }

  if ! new_container="$(docker run -d \
    --name falkordb \
    --restart unless-stopped \
    --label "${NF_FALKORDB_LABEL}" \
    --mount "$mount_spec" \
    -p 127.0.0.1:6379:6379 \
    "${NF_FALKORDB_IMAGE}")"; then
    docker rename "$backup_name" "$old_name" || return 1
    docker start "$old_name" > /dev/null || return 1
    return 1
  fi

  if ! docker ps --filter "id=${new_container}" --format '{{.ID}}' | grep -q .; then
    docker rm -f "$new_container" > /dev/null || true
    docker rename "$backup_name" "$old_name" || return 1
    docker start "$old_name" > /dev/null || return 1
    return 1
  fi

  docker rm "$backup_name" > /dev/null || return 1
  log_info "Rebound FalkorDB to loopback. Remote access is no longer possible because the unauthenticated store is local-only."
}

migrate_0_5_0_deploy_optional_mcp_instructions() {
  local novels="${NF_NOVELS_DIR:-${HOME}/novels}"
  local payload="${NF_PAYLOAD_DIR:-}"

  [[ -d "$novels" ]] || return 0
  if [[ -z "$payload" || ! -d "${payload}/skills" ]]; then
    echo "migrate_0_5_0: no payload directory at '${payload}/skills'" >&2
    return 1
  fi

  nf_deploy_reset
  nf_deploy_file "${payload}/AGENTS.md" "$novels" "AGENTS.md" || return 1
  nf_deploy_file "${payload}/skills/story-memory/SKILL.md" "$novels" ".opencode/skills/story-memory/SKILL.md" || return 1
  nf_deploy_file "${payload}/skills/narrative-workshop/SKILL.md" "$novels" ".opencode/skills/narrative-workshop/SKILL.md" || return 1
}

migrate_0_5_0_trim_mcp_provisioning() {
  migrate_0_5_0_remove_mem0 || return 1
  migrate_0_5_0_rebind_falkordb || return 1
  migrate_0_5_0_deploy_optional_mcp_instructions
}
