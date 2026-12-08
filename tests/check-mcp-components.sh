#!/usr/bin/env bash

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

check_inventory() {
  local inventory="${1:-${REPO_ROOT}/mcp-components.conf}"
  local content_root="${2:-${REPO_ROOT}}"
  local component classification provisioned pattern sources _evidence
  local source found status=0

  while IFS='|' read -r component classification provisioned pattern sources _evidence; do
    [[ -n "$component" && "${component#\#}" == "$component" ]] || continue

    case "$classification" in
      required | optional | orphaned) ;;
      *)
        printf 'invalid classification for %s: %s\n' "$component" "$classification" >&2
        status=1
        continue
        ;;
    esac

    if [[ "$classification" == orphaned ]]; then
      if [[ "$provisioned" != no || -n "$pattern" || -n "$sources" ]]; then
        printf 'invalid withdrawn-component tombstone: %s\n' "$component" >&2
        status=1
      fi
      continue
    fi

    if [[ "$provisioned" != yes ]]; then
      continue
    fi

    found=false
    if [[ -n "$pattern" && -n "$sources" ]]; then
      while IFS= read -r source; do
        [[ -f "${content_root}/${source}" ]] || continue
        if grep -Eq "$pattern" "${content_root}/${source}"; then
          found=true
          break
        fi
      done <<< "${sources//,/$'\n'}"
    fi

    if [[ "$found" != true ]]; then
      printf 'orphaned provisioned component: %s\n' "$component" >&2
      status=1
    fi
  done < "$inventory"

  return "$status"
}

check_scopes() {
  local content_root="${1:-${REPO_ROOT}}"
  shift || true
  local files=("$@")
  local file line number status=0
  local call_pattern='(search_nodes|search_memory_facts|get_episodes|add_memory)[:(]'

  if [[ ${#files[@]} -eq 0 ]]; then
    files=(
      "templates/skills/story-memory/SKILL.md"
      "templates/AGENTS.md"
    )
  fi

  for file in ${files[@]+"${files[@]}"}; do
    number=0
    while IFS= read -r line || [[ -n "$line" ]]; do
      number=$((number + 1))
      if [[ "$line" =~ $call_pattern ]] &&
         [[ "$line" != *"group_id"* ]]; then
        printf '%s:%s: scoped-store example omits group_id/group_ids\n' "$file" "$number" >&2
        status=1
      fi
    done < "${content_root}/${file}"
  done

  return "$status"
}

case "${1:-all}" in
  inventory)
    shift
    check_inventory "$@"
    ;;
  scopes)
    shift
    check_scopes "$@"
    ;;
  all)
    check_inventory && check_scopes
    ;;
  *)
    printf 'usage: %s [all|inventory|scopes] [arguments...]\n' "${0##*/}" >&2
    exit 2
    ;;
esac
