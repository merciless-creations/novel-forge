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
  "0.6.0:migrate_0_6_0_document_lifecycle"
  "0.7.0:migrate_0_7_0_region_boundary"
  "0.8.0:migrate_0_8_0_installer_boundary_hardening"
  "0.9.0:migrate_0_9_0_seal_existing_ledgers"
  "0.10.0:migrate_0_10_0_remove_ai_writers_workshop"
  "0.11.0:migrate_0_11_0_enforce_canon_os_boundary"
  "0.12.0:migrate_0_12_0_service_command"
  "0.13.0:migrate_0_13_0_service_account_home"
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

  migrate_publish_staged_inbox_jobs "$inbox" || return 1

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

# Migration jobs already have complete manifests before legacy content enters
# tmp/. Finishing that forward-only transaction matches live intake and avoids
# putting author content back under a legacy name the new watcher may misread.
migrate_publish_staged_inbox_jobs() {
  local inbox="$1"
  local staged job destination

  for staged in "${inbox}/tmp"/*/; do
    [[ -d "$staged" && -f "${staged}/.migration-0.3.0" ]] || continue
    job="$(basename "$staged")"
    destination="${inbox}/ready/${job}"

    if [[ -d "${staged}/content" && -f "${staged}/manifest.json" ]]; then
      [[ ! -e "$destination" ]] || return 1
      mv "${staged%/}" "$destination" || return 1
      continue
    fi

    # No content means interruption happened before the atomic legacy-directory
    # move. Only migration-owned bookkeeping exists here; the source is intact.
    rm -f "${staged}/.migration-0.3.0" "${staged}/manifest.json" || return 1
    rmdir "${staged%/}" || return 1
  done
}

# nf_write_manifest reads its fields from the NF_* globals set below. That data
# flow crosses into intake.sh, where the linter cannot follow it.
# shellcheck disable=SC2034
migrate_inbox_dir_to_job() {
  local inbox="$1"
  local name="$2"
  local job tmp_job entries

  entries="$(cd "${inbox}/${name}" && find . -type f | sed 's|^\./||')" || return 1
  job="$(nf_new_job_id)" || return 1
  tmp_job="${inbox}/tmp/${job}"

  mkdir -p "$tmp_job" || return 1

  : > "${tmp_job}/.migration-0.3.0" || return 1

  NF_JOB_ID="$job"
  # The old layout kept no copy of the dropped file, so there is no checksum
  # and no archived source to record. Its directory name was the filename with
  # the extension stripped, which is the only provenance that survived.
  NF_SOURCE_FILENAME="$name"
  NF_SOURCE_SHA256=""
  NF_ARCHIVED_PATH=""
  NF_DUPLICATE_OF=""
  NF_ACCEPTED_AT="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

  # A completed manifest marks this as a migration-owned transaction. Writing
  # it before the rename means content in tmp/ is always safe to publish later.
  nf_write_manifest "$tmp_job" "migrated" "pre_transactional_inbox" "$entries" || return 1

  # A single rename puts the old directory where content belongs. Nothing is
  # copied and nothing is removed, so an interruption leaves either the
  # original directory or a complete job, never a half-migrated one.
  mv "${inbox}/${name}" "${tmp_job}/content" || return 1

  mv "$tmp_job" "${inbox}/ready/${job}" || return 1
}

# Load the lifecycle vocabulary and ledger writer only when this migration is
# reached. Older migrations remain usable in the small dependency environment
# they originally required.
nf_migration_load_lifecycle_dependencies() {
  local lib_dir

  command -v nf_lifecycle_state_known > /dev/null 2>&1 &&
    command -v nf_ledger_append > /dev/null 2>&1 && return 0

  lib_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || return 1
  # shellcheck source=lib/lifecycle.sh
  source "${lib_dir}/lifecycle.sh" || return 1
  # shellcheck source=lib/ledger.sh
  source "${lib_dir}/ledger.sh"
}

NF_MIGRATION_FRONT_MATTER_RESULT=""
NF_MIGRATION_FRONT_MATTER_STYLE=""
NF_MIGRATION_FRONT_MATTER_STATUS=""
NF_MIGRATION_FRONT_MATTER_OFFSET=0
NF_MIGRATION_FRONT_MATTER_STATUS_OFFSET=0
NF_MIGRATION_FRONT_MATTER_STATUS_LENGTH=0

# Parse only the top-level shape needed by the migration. Unsupported or
# ambiguous YAML is rejected rather than normalised by a serializer.
nf_migration_parse_front_matter() {
  local file="$1"
  local metadata

  NF_MIGRATION_FRONT_MATTER_RESULT="unparseable"
  NF_MIGRATION_FRONT_MATTER_STYLE=""
  NF_MIGRATION_FRONT_MATTER_STATUS=""
  NF_MIGRATION_FRONT_MATTER_OFFSET=0
  NF_MIGRATION_FRONT_MATTER_STATUS_OFFSET=0
  NF_MIGRATION_FRONT_MATTER_STATUS_LENGTH=0

  metadata="$(LC_ALL=C awk '
    function logical_line(raw, value) {
      value = raw
      sub(/\r$/, "", value)
      return value
    }
    NR == 1 {
      line = logical_line($0)
      if (line != "---") {
        result = "no_front_matter"
        finished = 1
        exit
      }
      style = ($0 ~ /\r$/) ? "crlf" : "lf"
      offset = length($0) + 1
      next
    }
    !finished {
      line = logical_line($0)
      if (line == "---") {
        close_offset = offset
        closed = 1
        finished = 1
        next
      }
      if (line ~ /^status:[[:space:]]*/) {
        status_count++
        status_offset = offset
        status_length = length($0) + 1
        status = line
        sub(/^status:[[:space:]]*/, "", status)
        sub(/[[:space:]]+#.*$/, "", status)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", status)
        if ((status ~ /^".*"$/) || (status ~ /^\047.*\047$/)) {
          status = substr(status, 2, length(status) - 2)
        }
      } else if (line !~ /^[[:space:]]*$/ &&
                 line !~ /^[[:space:]]*#/ &&
                 line !~ /^[[:space:]]+/ &&
                 line !~ /^[A-Za-z_][A-Za-z0-9_-]*:[[:space:]]*/) {
        invalid = 1
      }
      offset += length($0) + 1
    }
    END {
      if (result == "no_front_matter") {
        print "no_front_matter"
      } else if (!closed || invalid || status_count > 1) {
        print "unparseable"
      } else {
        if (status_count == 0) status = "__MISSING__"
        printf "ok\t%s\t%d\t%s\t%d\t%d\n", style, close_offset, status, status_offset, status_length
      }
    }
  ' "$file")" || return 1

  case "$metadata" in
    no_front_matter)
      NF_MIGRATION_FRONT_MATTER_RESULT="no_front_matter"
      return 0
      ;;
    unparseable)
      return 0
      ;;
    ok$'\t'*)
      IFS=$'\t' read -r \
        NF_MIGRATION_FRONT_MATTER_RESULT \
        NF_MIGRATION_FRONT_MATTER_STYLE \
        NF_MIGRATION_FRONT_MATTER_OFFSET \
        NF_MIGRATION_FRONT_MATTER_STATUS \
        NF_MIGRATION_FRONT_MATTER_STATUS_OFFSET \
        NF_MIGRATION_FRONT_MATTER_STATUS_LENGTH <<< "$metadata"
      return 0
      ;;
  esac

  return 1
}

nf_migration_write_status() {
  local file="$1"
  local status="$2"
  local offset="$NF_MIGRATION_FRONT_MATTER_OFFSET"
  local skip="$NF_MIGRATION_FRONT_MATTER_OFFSET"
  local temporary="${file}.lifecycle.$$"
  local ending=$'\n'

  if [[ "$NF_MIGRATION_FRONT_MATTER_STYLE" == "crlf" ]]; then
    ending=$'\r\n'
  fi
  if [[ "$NF_MIGRATION_FRONT_MATTER_STATUS" != "__MISSING__" ]]; then
    offset="$NF_MIGRATION_FRONT_MATTER_STATUS_OFFSET"
    skip=$((offset + NF_MIGRATION_FRONT_MATTER_STATUS_LENGTH))
  fi

  cp -p "$file" "$temporary" || return 1
  (
    dd if="$file" bs=1 count="$offset" 2> /dev/null || exit 1
    printf 'status: %s%s' "$status" "$ending"
    dd if="$file" bs=1 skip="$skip" 2> /dev/null || exit 1
  ) > "$temporary" || return 1
  mv "$temporary" "$file"
}

# Ledger input globals are the public cross-module interface consumed by
# nf_ledger_append, which static analysis cannot follow through sourcing.
# shellcheck disable=SC2034
nf_migration_record_document() {
  local series="$1"
  local relative="$2"
  local prior="$3"
  local target="$4"
  local file="${series}/${relative}"

  if nf_ledger_latest_for_path "$series" "$relative" &&
     [[ "$NF_LEDGER_LATEST_STATE" == "$target" ]]; then
    return 0
  fi

  NF_LEDGER_DOCUMENT_PATH="$relative"
  NF_LEDGER_CONTENT_HASH="$(nf_sha256 "$file")" || return 1
  NF_LEDGER_PRIOR_STATE="$prior"
  NF_LEDGER_NEW_STATE="$target"
  NF_LEDGER_ACTOR="migration"
  NF_LEDGER_CONFIRMATION_REF=""
  NF_LEDGER_TRANSACTION_ID=""
  NF_LEDGER_SOURCE_ARTEFACT=""
  NF_LEDGER_SUPERSEDED_BY=""
  nf_ledger_append "$series"
}

nf_migration_document_paths() {
  local series="$1"

  find "$series" -type f -name '*.md' \( \
    -path "${series}/canon/*" -o \
    -path "${series}/lore/*" -o \
    -path '*/manuscript/*' -o \
    -path '*/outline/*' \
  \) -print0
}

migrate_0_6_0_document_lifecycle() {
  local novels="${NF_NOVELS_DIR:-${HOME}/novels}"
  local series_file series file relative prior target
  local accepted=0 imported=0 skipped=0
  local draft_mappings=""

  nf_migration_load_lifecycle_dependencies || return 1

  if [[ -d "$novels" ]]; then
    while IFS= read -r -d '' series_file; do
      series="$(dirname "$series_file")"
      while IFS= read -r -d '' file; do
        relative="${file#"${series}/"}"
        nf_migration_parse_front_matter "$file" || return 1
        case "$NF_MIGRATION_FRONT_MATTER_RESULT" in
          no_front_matter)
            printf 'skipped (no YAML front matter): %s\n' "$relative"
            skipped=$((skipped + 1))
            continue
            ;;
          unparseable)
            printf 'skipped (unparseable YAML front matter): %s\n' "$relative"
            skipped=$((skipped + 1))
            continue
            ;;
        esac

        case "$NF_MIGRATION_FRONT_MATTER_STATUS" in
          __MISSING__)
            prior="imported"
            target="accepted"
            nf_migration_write_status "$file" "$target" || return 1
            accepted=$((accepted + 1))
            ;;
          draft)
            prior="draft"
            target="imported"
            nf_migration_write_status "$file" "$target" || return 1
            imported=$((imported + 1))
            draft_mappings="${draft_mappings}${relative}"$'\n'
            ;;
          *)
            target="$NF_MIGRATION_FRONT_MATTER_STATUS"
            if ! nf_lifecycle_state_known "$target"; then
              printf 'skipped (unknown lifecycle status %s): %s\n' "$target" "$relative"
              skipped=$((skipped + 1))
              continue
            fi
            prior="$target"
            ;;
        esac

        nf_migration_record_document "$series" "$relative" "$prior" "$target" || return 1
      done < <(nf_migration_document_paths "$series")
    done < <(find "$novels" -type f -name 'SERIES.yaml' -print0)
  fi

  marker_set "document_lifecycle_migration" "0.6.0" || return 1
  printf 'Document lifecycle migration: accepted=%d imported=%d skipped=%d\n' \
    "$accepted" "$imported" "$skipped"
  while IFS= read -r relative; do
    [[ -n "$relative" ]] || continue
    printf 'draft -> imported: %s\n' "$relative"
  done <<< "$draft_mappings"
}

nf_region_boundary_enable_allowed() {
  local completed=""

  if ! completed="$(marker_get document_lifecycle_migration)" ||
     [[ "$completed" != "0.6.0" ]]; then
    echo "region boundary disabled: document lifecycle migration has not completed" >&2
    return 1
  fi
}

# enforce-canon-os-boundary Task 2.15: extends this existing sweep — already
# run by setup.sh on every install, upgrade, and --repair — to also apply the
# service account's write ACL to .forge/staging/ and .forge/received/ for
# every series it finds, so a series the author creates by hand after
# installation is covered the next time setup.sh runs, with no root-wide
# default ACL and no administrator privilege (the author already owns every
# series directory they create). The ACL half is skipped, not failed, when
# no service account is configured or provisioned yet — callers that only
# care about directory creation (every test that sources this file without
# also sourcing lib/service_account.sh, and any install step that runs this
# before Task Group 1 provisions the account) keep working unchanged.
nf_create_series_staging() {
  local novels="${NF_NOVELS_DIR:-${HOME}/novels}"
  local account="${NF_SERVICE_ACCOUNT_NAME:-}"
  local series_file series_dir

  [[ -d "$novels" ]] || return 0
  while IFS= read -r -d '' series_file; do
    series_dir="$(dirname "$series_file")"
    mkdir -p "${series_dir}/.forge/staging" "${series_dir}/.forge/received" || return 1
    if [[ -n "$account" ]] && id -u "$account" > /dev/null 2>&1; then
      nf_acl_grant_tree_write "${series_dir}/.forge/staging" "$account" || return 1
      nf_acl_grant_tree_write "${series_dir}/.forge/received" "$account" || return 1
    fi
  done < <(find "$novels" -type f -name 'SERIES.yaml' -print0)
}

migrate_0_7_0_region_boundary() {
  nf_region_boundary_enable_allowed || return 1
  nf_create_series_staging || return 1
  if command -v install_opencode_json > /dev/null 2>&1; then
    install_opencode_json || return 1
  fi
  marker_set "region_boundary" "0.7.0"
}

migrate_0_8_0_installer_boundary_hardening() {
  local payload="${NF_PAYLOAD_DIR:-}"
  local skill name path

  nf_region_boundary_enable_allowed || return 1
  if command -v nf_deploy_repository_scaffolding > /dev/null 2>&1 &&
     command -v nf_deploy_editorial_payload > /dev/null 2>&1 &&
     command -v install_watcher > /dev/null 2>&1; then
    nf_deploy_reset || return 1
    nf_deploy_editorial_payload > /dev/null || return 1
    nf_deploy_repository_scaffolding || return 1
    nf_create_series_staging || return 1
    install_watcher || return 1
  fi
  if command -v install_opencode_json > /dev/null 2>&1; then
    install_opencode_json || return 1
  fi

  if command -v install_watcher > /dev/null 2>&1; then
    for name in watcher platform notify intake promotion confirm untrusted ledger findings lifecycle; do
      path="${NF_NOVELS_DIR}/.novel-forge/${name}.sh"
      [[ -f "$path" ]] || {
        echo "migrate_0_8_0: ${name}.sh was not installed" >&2
        return 1
      }
    done
    [[ -x "${NF_NOVELS_DIR}/.novel-forge/novel-forge" ]] || {
      echo "migrate_0_8_0: author command payload was not installed" >&2
      return 1
    }
    [[ -x "${HOME}/.local/bin/novel-forge" ]] || {
      echo "migrate_0_8_0: author command launcher was not installed" >&2
      return 1
    }
    for path in AGENTS.md "AI Prompt.md" opencode.json; do
      [[ -f "${NF_NOVELS_DIR}/${path}" ]] || {
        echo "migrate_0_8_0: ${path} was not installed" >&2
        return 1
      }
    done
    for skill in "${payload}"/skills/*/SKILL.md; do
      [[ -f "$skill" ]] || continue
      name="$(basename "$(dirname "$skill")")"
      [[ -f "${NF_NOVELS_DIR}/.opencode/skills/${name}/SKILL.md" ]] || {
        echo "migrate_0_8_0: skill ${name} was not installed" >&2
        return 1
      }
    done
  fi
  marker_set "installer_boundary_hardening" "0.8.0"
}

# Ledgers written before sealing existed carry no seal, and an unsealed ledger
# is now refused on every read and append. Adoption cannot authenticate that
# history — it only records what is already on disk — so it runs once here,
# where an upgrade can report it, rather than silently on first use.
migrate_0_9_0_seal_existing_ledgers() {
  local novels="${NF_NOVELS_DIR:-${HOME}/novels}"
  local series_file series_dir adopted=0 sealed=0

  [[ -d "$novels" ]] || return 0
  nf_migration_load_lifecycle_dependencies || return 1

  while IFS= read -r -d '' series_file; do
    series_dir="$(dirname "$series_file")"
    [[ -f "${series_dir}/.forge/lifecycle.jsonl" ]] || continue

    if [[ -f "$(nf_ledger_seal_path "$series_dir")" ]]; then
      sealed=$((sealed + 1))
      continue
    fi

    if ! nf_ledger_adopt_legacy_seal "$series_dir"; then
      echo "migrate_0_9_0: could not seal ${series_dir}: ${NF_LEDGER_FAIL_DETAIL}" >&2
      return 1
    fi
    adopted=$((adopted + 1))
    printf 'sealed existing lifecycle history: %s\n' "${series_dir#"${novels}"/}"
  done < <(find "$novels" -type f -name 'SERIES.yaml' -print0)

  printf 'Lifecycle seal migration: adopted=%d already-sealed=%d\n' "$adopted" "$sealed"
  if [[ $adopted -gt 0 ]]; then
    printf 'Adoption records the history that was already on disk; it cannot prove that history was never edited.\n'
  fi
  marker_set "lifecycle_seal_migration" "0.9.0"
}

# The result globals let migration and direct uninstall report only outcomes
# that this ownership predicate actually verified.
NF_OWNED_DIRECTORY_RESULT=""
NF_OWNED_DIRECTORY_DETAIL=""

nf_withdraw_owned_directory() {
  local marker_key="$1"
  local token_key="$2"
  local expected="$3"
  local recorded token actual

  NF_OWNED_DIRECTORY_RESULT="absent"
  NF_OWNED_DIRECTORY_DETAIL=""
  [[ -e "$expected" ]] || return 0

  recorded="$(marker_get "$marker_key")" || {
    NF_OWNED_DIRECTORY_RESULT="preserved"
    NF_OWNED_DIRECTORY_DETAIL="the install marker does not record an owned path"
    log_warn "Left ${expected} in place because ${NF_OWNED_DIRECTORY_DETAIL}."
    return 0
  }
  if [[ "${recorded%/}" != "${expected%/}" ]]; then
    NF_OWNED_DIRECTORY_RESULT="preserved"
    NF_OWNED_DIRECTORY_DETAIL="the recorded ownership path is ${recorded}, not ${expected}"
    log_warn "Left ${expected} in place because ${NF_OWNED_DIRECTORY_DETAIL}."
    return 0
  fi
  token="$(marker_get "$token_key")" || {
    NF_OWNED_DIRECTORY_RESULT="preserved"
    NF_OWNED_DIRECTORY_DETAIL="the install marker has no ownership token"
    log_warn "Left ${expected} in place because ${NF_OWNED_DIRECTORY_DETAIL}."
    return 0
  }
  if [[ ! -f "${expected}/.novel-forge-owner" ]]; then
    NF_OWNED_DIRECTORY_RESULT="preserved"
    NF_OWNED_DIRECTORY_DETAIL="its on-disk ownership marker is absent"
    log_warn "Left ${expected} in place because ${NF_OWNED_DIRECTORY_DETAIL}."
    return 0
  fi
  actual="$(< "${expected}/.novel-forge-owner")"
  if [[ "$actual" != "$token" ]]; then
    NF_OWNED_DIRECTORY_RESULT="preserved"
    NF_OWNED_DIRECTORY_DETAIL="its on-disk ownership token does not match the install record"
    log_warn "Left ${expected} in place because ${NF_OWNED_DIRECTORY_DETAIL}."
    return 0
  fi

  rm -rf -- "$expected" || return 1
  NF_OWNED_DIRECTORY_RESULT="removed"
}

NF_WORKSHOP_CONFIG_RESULT=""
NF_WORKSHOP_CONFIG_BACKUP=""

migrate_remove_writers_workshop_config() {
  local config="$1"
  local novels="$2"
  local tmp jq_error jq_status

  NF_WORKSHOP_CONFIG_RESULT="absent"
  NF_WORKSHOP_CONFIG_BACKUP=""
  [[ -f "$config" ]] || return 0
  if ! command -v jq > /dev/null 2>&1; then
    log_error "Cannot remove AI Writers Workshop from ${config}: jq is unavailable."
    return 1
  fi
  if jq_error="$(jq -e . "$config" 2>&1 > /dev/null)"; then
    :
  else
    jq_status=$?
    if [[ "$jq_error" == *"parse error:"* ]]; then
      log_error "Cannot remove AI Writers Workshop: ${config} is not valid JSON: ${jq_error}"
    elif [[ $jq_status -eq 4 && -z "$jq_error" ]]; then
      log_error "Cannot remove AI Writers Workshop: ${config} does not contain a JSON value."
    else
      log_error "Cannot validate ${config} with jq: ${jq_error}"
    fi
    return 1
  fi
  if ! jq -e '.mcp | type == "object" and has("ai-writers-workshop")' \
       "$config" > /dev/null; then
    return 0
  fi

  NF_WORKSHOP_CONFIG_BACKUP="$(migrate_backup_mem0_file \
    "$config" "$novels" "opencode.json")" || return 1
  tmp="${config}.writers-workshop-removal.$$"
  jq 'del(.mcp["ai-writers-workshop"])' "$config" > "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  mv "$tmp" "$config" || {
    rm -f "$tmp"
    return 1
  }
  NF_WORKSHOP_CONFIG_RESULT="removed"
}

migrate_0_10_0_remove_ai_writers_workshop() {
  local novels="${NF_NOVELS_DIR:-${HOME}/novels}"
  local payload="${NF_PAYLOAD_DIR:-}"
  local checkout="${NF_LEGACY_WRITERS_WORKSHOP_DIR:-${HOME}/.local/share/mcp-servers/ai_writers_workshop}"

  command -v nf_deploy_file > /dev/null 2>&1 || {
    echo "migrate_0_10_0: deploy.sh is not loaded" >&2
    return 1
  }
  if [[ -z "$payload" || ! -f "${payload}/references/narrative-patterns.md" ]]; then
    echo "migrate_0_10_0: replacement narrative reference is unavailable" >&2
    return 1
  fi

  nf_deploy_reset || return 1
  nf_deploy_file "${payload}/references/narrative-patterns.md" "$novels" \
    ".opencode/references/narrative-patterns.md" || return 1
  nf_deploy_file "${payload}/skills/narrative-workshop/SKILL.md" "$novels" \
    ".opencode/skills/narrative-workshop/SKILL.md" || return 1
  nf_deploy_file "${payload}/AGENTS.md" "$novels" "AGENTS.md" || return 1
  log_info "Deployed the local narrative reference, narrative-workshop skill, and editorial instructions."

  migrate_remove_writers_workshop_config "${novels}/opencode.json" "$novels" || return 1
  nf_withdraw_owned_directory owned_writers_workshop_dir \
    owned_writers_workshop_token "$checkout" || return 1

  marker_unset "with_writers_workshop" || return 1
  marker_unset "pin_writers_workshop" || return 1
  marker_unset "owned_writers_workshop_dir" || return 1
  marker_unset "owned_writers_workshop_token" || return 1

  if [[ "$NF_WORKSHOP_CONFIG_RESULT" == "removed" ]]; then
    log_info "Removed the AI Writers Workshop MCP configuration entry."
    log_warn "AI Writers Workshop configuration backup: ${NF_WORKSHOP_CONFIG_BACKUP}"
  fi
  case "$NF_OWNED_DIRECTORY_RESULT" in
    removed)
      log_info "Removed framework-owned AI Writers Workshop checkout: ${checkout}"
      ;;
    preserved)
      log_warn "Preserved AI Writers Workshop checkout: ${NF_OWNED_DIRECTORY_DETAIL}."
      ;;
  esac

  marker_set "remove_ai_writers_workshop_migration" "0.10.0"
}

# enforce-canon-os-boundary Task 11.1: the migration that actually reaches an
# existing install. Every function it calls already exists for a fresh
# install/`--repair` and is already idempotent on its own, which is what
# makes re-running this migration a no-op (Task 11.15) and what makes
# resuming after an interruption at any one step safe (Tasks 11.13-11.14):
# nothing here tracks its own progress, because every step it calls already
# tolerates being asked to do work that is already done. Order matters and
# is fixed: service account, then metadata baseline, then ACL grants, then
# service-topology conversion — capturing before granting is a spec
# requirement, not a style choice.
#
# This file is sourced on its own by its own test suite and by a few other
# migrations (nf_migration_load_lifecycle_dependencies does the same thing
# for lib/lifecycle.sh/lib/ledger.sh). The setup.sh-level steps below are
# guarded with `command -v` the same way migrate_0_7_0_region_boundary and
# migrate_0_8_0_installer_boundary_hardening already guard
# install_opencode_json/install_watcher: real when setup.sh already defined
# them (always true inside an actual `setup.sh --upgrade` run), skipped in a
# lib-only context. The service account step is not optional the same way,
# so when setup.sh's nf_service_account_provision wrapper is unavailable
# this loads lib/service_account.sh/lib/metadata.sh directly and calls
# nf_service_account_ensure() itself.
nf_migration_load_service_account_dependencies() {
  local lib_dir

  lib_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || return 1

  command -v nf_metadata_capture_tree > /dev/null 2>&1 || {
    # shellcheck source=lib/metadata.sh
    source "${lib_dir}/metadata.sh" || return 1
  }
  command -v nf_service_account_ensure > /dev/null 2>&1 || {
    # shellcheck source=lib/service_account.sh
    source "${lib_dir}/service_account.sh" || return 1
  }
}

nf_migration_acl_tooling_present() {
  [[ "${NF_OS}" == "linux" ]] || return 0
  command -v setfacl > /dev/null 2>&1 && return 0
  echo "migrate_0_11_0: setfacl is missing; install the 'acl' package, then re-run the upgrade" >&2
  return 1
}

migrate_0_11_0_enforce_canon_os_boundary() {
  # An upgrade never runs install_system_deps, so unlike a fresh install
  # nothing here has installed the Linux ACL tooling this migration depends
  # on. Checked before the account is provisioned: without it the migration
  # creates an OS account and captures a baseline, then fails at the grant
  # claiming the filesystem is incapable, when the real answer is one
  # package.
  nf_migration_acl_tooling_present || return 1

  if command -v nf_service_account_provision > /dev/null 2>&1; then
    nf_service_account_provision || return 1
  else
    nf_migration_load_service_account_dependencies || {
      echo "migrate_0_11_0: service_account.sh/metadata.sh could not be loaded" >&2
      return 1
    }
    if nf_service_account_ensure; then
      case "$NF_SERVICE_ACCOUNT_RESULT" in
        created)  echo "migrate_0_11_0: created service account ${NF_SERVICE_ACCOUNT_NAME}" ;;
        hardened) echo "migrate_0_11_0: service account ${NF_SERVICE_ACCOUNT_NAME} already existed and verified as Novel Forge's; re-hardened" ;;
      esac
    else
      echo "migrate_0_11_0: could not provision ${NF_SERVICE_ACCOUNT_NAME} (${NF_SA_FAIL_REASON}): ${NF_SA_FAIL_DETAIL}" >&2
      return 1
    fi
  fi

  # Deploys/refreshes the watcher, the author command, and
  # lib/health_probe.sh under the novels repository before the service
  # topology conversion below ever points a unit at
  # <novels>/.novel-forge/health_probe.sh: an install that reached 0.8.0 (or
  # later) before the health probe existed has never had install_watcher
  # deploy that file, and this step is what guarantees it exists here rather
  # than assuming a past migration already put it there.
  if command -v install_watcher > /dev/null 2>&1; then
    install_watcher || return 1
  fi

  # Task 11.2-11.8 / Fresh-install-and-migration baseline capture: MUST run
  # before either ACL grant step below ever changes an owning user, group,
  # mode, or ACL entry, so uninstall can restore exactly what an upgraded
  # install had before this migration touched it (service-account-isolation's
  # metadata-capture requirement; this ordering is itself a requirement, not
  # an implementation choice).
  if command -v nf_capture_fresh_install_metadata_baseline > /dev/null 2>&1; then
    nf_capture_fresh_install_metadata_baseline || return 1
  fi

  # Task 11.9-11.11: the idempotent ACL/ownership conversion for every
  # protected path under the novels repository and every off-repository
  # grant, including the macOS direct-ACE retrofit for existing content —
  # nf_service_account_apply_acls already performs all three through the
  # same nf_acl_grant_tree_read/_write/_read_write primitives a fresh
  # install uses, because those primitives apply the plain ACE to every
  # existing path directly (not only the inheritable default entry), which
  # is exactly Task 2.4/11.11's macOS retrofit requirement.
  if command -v nf_service_account_apply_acls > /dev/null 2>&1; then
    nf_service_account_apply_acls || return 1
  fi

  # Task 11.12: stops the prior per-user service, installs the system-level
  # service, verifies the health probe, and only then removes the prior
  # unit file — see nf_migrate_opencode_service_to_system_account()'s own
  # header in setup.sh for why that exact order matters.
  if command -v nf_migrate_opencode_service_to_system_account > /dev/null 2>&1; then
    nf_migrate_opencode_service_to_system_account || return 1
  fi

  marker_set "enforce_canon_os_boundary_migration" "0.11.0"
}

# The unit 0.11.0 just installed (or that an older install already carries)
# has "opencode web" baked into ExecStart/ProgramArguments: it predates
# nf_detect_opencode_serve_command, and a 2.x OpenCode upgraded into place
# under that unit crash-restart-loops forever on "Unrecognized flag: --port"
# because `web` no longer exists. Detection has to reach an install that
# already exists, not just a fresh one, which is what re-rendering and
# reinstalling the unit here does: install_opencode_systemd_service()/
# install_opencode_launchd_daemon() already call the detector and substitute
# its answer (this file's own setup.sh-level edit), so running them again is
# the whole fix. Guarded with `command -v` the same way every setup.sh-level
# step in migrate_0_11_0_enforce_canon_os_boundary above is, for the same
# lib-only-sourcing reason.
migrate_0_12_0_service_command() {
  local novels="${NF_NOVELS_DIR:-${HOME}/novels}"
  local payload="${NF_PAYLOAD_DIR:-}"
  local serve_command label

  command -v nf_detect_opencode_serve_command > /dev/null 2>&1 || {
    echo "migrate_0_12_0: platform.sh is not loaded" >&2
    return 1
  }
  nf_detect_opencode_serve_command "$NF_OPENCODE" || {
    echo "migrate_0_12_0: ${NF_OPENCODE_SERVE_COMMAND_FAIL_DETAIL}" >&2
    return 1
  }
  serve_command="$NF_OPENCODE_SERVE_COMMAND"
  echo "migrate_0_12_0: detected OpenCode subcommand '${serve_command}'"

  case "$NF_SERVICE_MANAGER" in
    systemd)
      if command -v install_opencode_systemd_service > /dev/null 2>&1 &&
         [[ -e "${NF_OPENCODE_SERVICE_DIR}/novel-forge-opencode.service" ]]; then
        install_opencode_systemd_service || return 1
        # daemon-reload (inside install_opencode_systemd_service) updates
        # systemd's stored unit definition, but a unit already active keeps
        # running the process it already started until asked to restart —
        # exactly the already-crash-looping unit this migration exists to
        # fix, which would otherwise sit on the stale definition until its
        # next crash cycle happens to land after the reload.
        if command -v nf_sa_priv > /dev/null 2>&1; then
          nf_sa_priv systemctl restart novel-forge-opencode.service || return 1
        fi
        command -v nf_verify_opencode_service_systemd > /dev/null 2>&1 &&
          { nf_verify_opencode_service_systemd || return 1; }
      fi
      ;;
    launchd)
      label="com.novel-forge.opencode"
      # NOT executable or verifiable from this Linux development machine;
      # written to launchd.plist(5)'s documented load/unload semantics and
      # must be confirmed on a real macOS host — the same caveat
      # lib/service_account.sh already carries for its dscl branches.
      # launchd reads a job's definition at load time, so rewriting the
      # plist file on disk (write_opencode_launchd_daemon_plist, called
      # from install_opencode_launchd_daemon below) does not by itself
      # change what an already-loaded job is running; it has to be
      # unloaded first.
      if command -v install_opencode_launchd_daemon > /dev/null 2>&1 &&
         [[ -e "${NF_OPENCODE_SERVICE_DIR}/${label}.plist" ]]; then
        if command -v nf_sa_priv > /dev/null 2>&1 &&
           nf_sa_priv launchctl list "$label" > /dev/null 2>&1; then
          nf_sa_priv launchctl unload "${NF_OPENCODE_SERVICE_DIR}/${label}.plist" || return 1
        fi
        install_opencode_launchd_daemon || return 1
        command -v nf_verify_opencode_service_launchd > /dev/null 2>&1 &&
          { nf_verify_opencode_service_launchd || return 1; }
      fi
      ;;
  esac

  # templates/skills/manuscript-processor/SKILL.md's Step 1/Step 7
  # processed.json closure-record schema is new since 0.9.0: an install
  # upgraded straight through still carries the pre-boundary copy telling
  # the agent to stage rather than honour the service account's
  # write-exactly-one-pre-existing-file boundary 0.11.0 installs. Redeployed
  # the same idempotent, backup-safe way migrate_0_4_0_deploy_every_skill
  # redeploys every skill.
  if command -v nf_deploy_skills > /dev/null 2>&1; then
    if [[ -z "$payload" || ! -d "${payload}/skills" ]]; then
      echo "migrate_0_12_0: no payload directory at '${payload}/skills'" >&2
      return 1
    fi
    nf_deploy_reset
    nf_deploy_skills "$payload" "$novels" > /dev/null || return 1
  fi

  marker_set "service_command_migration" "0.12.0"
}

# The managed OpenCode service has never successfully started on any install
# that reached 0.11.0/0.12.0: Environment=HOME=__HOME__ pointed the service
# account at the AUTHOR's home, OpenCode calls chmod(2) on its own state
# file under that HOME, chmod requires ownership (an ACL write grant is not
# enough), the file is author-owned, and every start exited EPERM in well
# under a second with Restart=on-failure looping it forever — the unit's
# ExecStartPre health probe passed every time, because the OS boundary
# itself was never the defect. Fixed by pointing HOME at the service
# account's own home (services/*'s new __AGENT_HOME__ substitution) and
# giving the account its own copy of the provider credential, since it can
# no longer reach the author's through its own HOME at all
# (nf_service_account_stage_opencode_credential, lib/service_account.sh).
# Reaches an existing install the same way migrate_0_12_0_service_command
# does: re-rendering and reinstalling the unit is what makes an
# already-installed, already-crash-looping unit pick up the corrected
# substitution, guarded with `command -v` for the identical lib-only-
# sourcing reason documented on migrate_0_11_0_enforce_canon_os_boundary.
# The account itself is not re-provisioned here: it already exists on any
# install old enough to need this migration, and nf_service_account_ensure()
# has nothing to fix that staging the credential and re-rendering the unit
# do not already cover.
migrate_0_13_0_service_account_home() {
  local label="com.novel-forge.opencode"

  nf_migration_load_service_account_dependencies || {
    echo "migrate_0_13_0: service_account.sh/metadata.sh could not be loaded" >&2
    return 1
  }

  # Staged before the unit is restarted/reloaded below, so the first start
  # under the corrected HOME already has a credential to find rather than
  # crashing once more on a now-merely-different failure.
  nf_service_account_stage_opencode_credential || {
    echo "migrate_0_13_0: could not stage the OpenCode provider credential (${NF_SA_FAIL_REASON}): ${NF_SA_FAIL_DETAIL}" >&2
    return 1
  }

  case "$NF_SERVICE_MANAGER" in
    systemd)
      if command -v install_opencode_systemd_service > /dev/null 2>&1 &&
         [[ -e "${NF_OPENCODE_SERVICE_DIR}/novel-forge-opencode.service" ]]; then
        install_opencode_systemd_service || return 1
        # daemon-reload (inside install_opencode_systemd_service) updates
        # systemd's stored unit definition, but the already-crash-looping
        # unit this migration exists to fix keeps restarting on its stale
        # (wrong-HOME) definition until explicitly restarted — identical
        # reasoning to migrate_0_12_0_service_command's own restart step.
        if command -v nf_sa_priv > /dev/null 2>&1; then
          nf_sa_priv systemctl restart novel-forge-opencode.service || return 1
        fi
        command -v nf_verify_opencode_service_systemd > /dev/null 2>&1 &&
          { nf_verify_opencode_service_systemd || return 1; }
      fi
      ;;
    launchd)
      # NOT executable or verifiable from this Linux development machine;
      # see migrate_0_12_0_service_command's identical launchd branch for
      # why the job has to be unloaded before a rewritten plist takes
      # effect.
      if command -v install_opencode_launchd_daemon > /dev/null 2>&1 &&
         [[ -e "${NF_OPENCODE_SERVICE_DIR}/${label}.plist" ]]; then
        if command -v nf_sa_priv > /dev/null 2>&1 &&
           nf_sa_priv launchctl list "$label" > /dev/null 2>&1; then
          nf_sa_priv launchctl unload "${NF_OPENCODE_SERVICE_DIR}/${label}.plist" || return 1
        fi
        install_opencode_launchd_daemon || return 1
        command -v nf_verify_opencode_service_launchd > /dev/null 2>&1 &&
          { nf_verify_opencode_service_launchd || return 1; }
      fi
      ;;
  esac

  marker_set "service_account_home_migration" "0.13.0"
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

migrate_backup_mem0_file() {
  local file="$1"
  local novels="$2"
  local label="$3"
  local backup

  backup="$(nf_backup_path "$novels" "$label")" || return 1
  mkdir -p "$(dirname "$backup")" || return 1
  cp -p "$file" "$backup" || return 1
  printf '%s\n' "$backup"
}

migrate_remove_mem0_credential() {
  local file="$1"
  local novels="$2"
  local label="$3"
  local backup

  [[ -f "$file" ]] || return 0
  if grep -qE '^(export )?MEM0_API_KEY=' "$file"; then
    backup="$(migrate_backup_mem0_file "$file" "$novels" "$label")" || return 1
    sed_i '/^export MEM0_API_KEY=/d' "$file" || return 1
    sed_i '/^MEM0_API_KEY=/d' "$file" || return 1
    printf '%s\n' "$backup"
  fi
}

migrate_remove_mem0_config() {
  local config="$1"
  local novels="$2"
  local tmp backup jq_error jq_status

  [[ -f "$config" ]] || return 0
  if ! command -v jq > /dev/null; then
    log_error "Cannot remove Mem0 from ${config}: jq is unavailable."
    return 1
  fi
  if jq_error="$(jq -e . "$config" 2>&1 > /dev/null)"; then
    :
  else
    jq_status=$?
    if [[ "$jq_error" == *"parse error:"* ]]; then
      log_error "Cannot remove Mem0: ${config} is not valid JSON: ${jq_error}"
    elif [[ $jq_status -eq 4 && -z "$jq_error" ]]; then
      log_error "Cannot remove Mem0: ${config} does not contain a JSON value."
    else
      log_error "Cannot validate ${config} with jq: ${jq_error}"
    fi
    return 1
  fi
  if ! jq -e '.mcp | type == "object" and has("mem0")' "$config" > /dev/null; then
    return 0
  fi

  backup="$(migrate_backup_mem0_file "$config" "$novels" "opencode.json")" || return 1
  tmp="${config}.mem0-removal.$$"
  jq 'del(.mcp.mem0)' "$config" > "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  mv "$tmp" "$config" || {
    rm -f "$tmp"
    return 1
  }
  printf '%s\n' "$backup"
}

migrate_0_5_0_remove_mem0() {
  local novels="${NF_NOVELS_DIR:-${HOME}/novels}"
  local removed=false
  local result backups=""

  if [[ -e "${HOME}/.local/bin/mem0-mcp-server" ]]; then
    log_warn "Left ${HOME}/.local/bin/mem0-mcp-server in place because nothing records the forge installing it."
  fi
  result="$(migrate_remove_mem0_config "${novels}/opencode.json" "$novels")" || return 1
  if [[ -n "$result" ]]; then
    backups="${backups}${result}"$'\n'
    removed=true
  fi
  result="$(migrate_remove_mem0_credential \
    "${NF_SHELL_CONFIG}" "$novels" "$(basename "${NF_SHELL_CONFIG}")")" || return 1
  if [[ -n "$result" ]]; then
    backups="${backups}${result}"$'\n'
    removed=true
  fi
  result="$(migrate_remove_mem0_credential \
    "${HOME}/.config/novel-forge/env" "$novels" "env")" || return 1
  if [[ -n "$result" ]]; then
    backups="${backups}${result}"$'\n'
    removed=true
  fi

  if [[ "$removed" == true ]]; then
    log_info "Removed Mem0 configuration and credential entries after preserving the original files."
    while IFS= read -r result; do
      [[ -n "$result" ]] || continue
      log_warn "Mem0 migration backup: ${result}"
    done <<< "$backups"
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
