#!/usr/bin/env bash
# deploy.sh — copies framework payload into the author's repository
# Sourced by other scripts. Do not execute directly. Requires platform.sh.
#
# NOTE: This file does NOT set -euo pipefail because it is sourced.
# Callers must set their own error handling.
#
# Deployment never destroys author content. Before replacing a file the author
# has edited, the existing content is copied to a uniquely named backup and the
# path is reported. Whether a file was edited is decided by comparing its
# checksum against the one recorded when the framework last wrote it; file
# timestamps cannot be used because clone, checkout, and copy all rewrite them.
#
# Every NF_* and NF_DEPLOY_* variable defined here is part of this module's
# public interface and is consumed by sourcing scripts.
# shellcheck disable=SC2034

NF_DEPLOY_MANIFEST_NAME=".novel-forge/deployed.manifest"
NF_DEPLOY_BACKUP_DIRNAME=".novel-forge/backups"

# Populated by deploy_* calls so the caller can summarise one deployment while
# backup notices remain pending until the run-level summary consumes them.
NF_DEPLOY_WRITTEN=0
NF_DEPLOY_UNCHANGED=0
NF_DEPLOY_BACKED_UP=()
NF_DEPLOY_BACKUPS_PENDING=()

nf_deploy_reset() {
  NF_DEPLOY_WRITTEN=0
  NF_DEPLOY_UNCHANGED=0
  NF_DEPLOY_BACKED_UP=()
}

nf_manifest_path() {
  printf '%s\n' "${1}/${NF_DEPLOY_MANIFEST_NAME}"
}

# Manifest lines are "<sha256> <framework-version> <repo-relative-path>". The
# path is last and unquoted so a path containing spaces still round-trips: the
# reader splits on the first two fields only.
nf_manifest_lookup() {
  local target_root="$1"
  local rel="$2"
  local manifest line sum rest

  manifest="$(nf_manifest_path "$target_root")"
  [[ -f "$manifest" ]] || return 1

  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    sum="${line%% *}"
    rest="${line#* }"
    rest="${rest#* }"
    if [[ "$rest" == "$rel" ]]; then
      printf '%s\n' "$sum"
      return 0
    fi
  done < "$manifest"

  return 1
}

nf_manifest_record() {
  local target_root="$1"
  local rel="$2"
  local sum="$3"
  local manifest tmp line keep rest

  manifest="$(nf_manifest_path "$target_root")"
  mkdir -p "$(dirname "$manifest")" || return 1
  tmp="${manifest}.tmp.$$"

  : > "$tmp" || return 1
  if [[ -f "$manifest" ]]; then
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      rest="${line#* }"
      keep="${rest#* }"
      [[ "$keep" == "$rel" ]] && continue
      printf '%s\n' "$line" >> "$tmp"
    done < "$manifest"
  fi

  printf '%s %s %s\n' "$sum" "${NF_FRAMEWORK_VERSION:-unknown}" "$rel" >> "$tmp"
  mv -f "$tmp" "$manifest"
}

# An author edited this file if its current content differs from what the
# framework recorded writing. With no manifest entry — every installation
# predating manifests — the honest answer is "assume they did".
nf_file_is_author_modified() {
  local target_root="$1"
  local rel="$2"
  local path="${target_root}/${rel}"
  local recorded current

  [[ -f "$path" ]] || return 1

  recorded="$(nf_manifest_lookup "$target_root" "$rel")" || return 0
  current="$(nf_sha256 "$path")" || return 0

  [[ "$current" != "$recorded" ]]
}

nf_backup_path() {
  local target_root="$1"
  local rel="$2"
  local dir base stamp candidate n

  dir="${target_root}/${NF_DEPLOY_BACKUP_DIRNAME}"
  base="$(basename "$rel")"
  stamp="$(date -u '+%Y%m%dT%H%M%SZ')"

  candidate="${dir}/${base}.${stamp}.bak"
  n=1
  while [[ -e "$candidate" ]]; do
    candidate="${dir}/${base}.${stamp}-${n}.bak"
    n=$((n + 1))
  done

  printf '%s\n' "$candidate"
}

# Install one payload file. Returns 0 on success regardless of whether a write
# was needed; the counters and NF_DEPLOY_BACKED_UP describe what happened.
nf_deploy_file() {
  local src="$1"
  local target_root="$2"
  local rel="$3"
  local dst="${target_root}/${rel}"
  local backup sum

  [[ -f "$src" ]] || {
    echo "nf_deploy_file: missing payload file: ${src}" >&2
    return 1
  }

  mkdir -p "$(dirname "$dst")" || return 1

  if [[ -f "$dst" ]] && cmp -s "$src" "$dst"; then
    NF_DEPLOY_UNCHANGED=$((NF_DEPLOY_UNCHANGED + 1))
    sum="$(nf_sha256 "$dst")" || return 1
    nf_manifest_record "$target_root" "$rel" "$sum" || return 1
    return 0
  fi

  if nf_file_is_author_modified "$target_root" "$rel"; then
    backup="$(nf_backup_path "$target_root" "$rel")"
    mkdir -p "$(dirname "$backup")" || return 1
    cp "$dst" "$backup" || return 1
    NF_DEPLOY_BACKED_UP+=("${rel} -> ${backup}")
    NF_DEPLOY_BACKUPS_PENDING+=("${rel} -> ${backup}")
  fi

  cp "$src" "$dst" || return 1
  NF_DEPLOY_WRITTEN=$((NF_DEPLOY_WRITTEN + 1))

  sum="$(nf_sha256 "$dst")" || return 1
  nf_manifest_record "$target_root" "$rel" "$sum"
}

nf_payload_skill_names() {
  local payload_root="$1"
  local dir name

  for dir in "${payload_root}"/skills/*/; do
    [[ -d "$dir" ]] || continue
    name="$(basename "$dir")"
    [[ -f "${dir}SKILL.md" ]] || {
      echo "nf_payload_skill_names: ${name} has no SKILL.md" >&2
      return 1
    }
    printf '%s\n' "$name"
  done
}

# The deployed set is read from the payload directory rather than a list, so a
# skill cannot be forgotten. Deployment then re-checks that every enumerated
# skill arrived, because a copy that silently did nothing is the failure this
# replaces.
nf_deploy_skills() {
  local payload_root="$1"
  local target_root="$2"
  local names name count=0

  names="$(nf_payload_skill_names "$payload_root")" || return 1

  if [[ -z "$names" ]]; then
    echo "nf_deploy_skills: no skills found under ${payload_root}/skills" >&2
    return 1
  fi

  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    nf_deploy_file \
      "${payload_root}/skills/${name}/SKILL.md" \
      "$target_root" \
      ".opencode/skills/${name}/SKILL.md" || return 1
    count=$((count + 1))
  done <<< "$names"

  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    if [[ ! -f "${target_root}/.opencode/skills/${name}/SKILL.md" ]]; then
      echo "nf_deploy_skills: ${name} was not installed" >&2
      return 1
    fi
  done <<< "$names"

  printf '%s\n' "$count"
}

nf_deploy_summary() {
  local entry

  if [[ $NF_DEPLOY_WRITTEN -eq 0 && $NF_DEPLOY_UNCHANGED -eq 0 &&
        ${#NF_DEPLOY_BACKUPS_PENDING[@]} -eq 0 ]]; then
    return 0
  fi

  if [[ $NF_DEPLOY_WRITTEN -gt 0 || $NF_DEPLOY_UNCHANGED -gt 0 ]]; then
    log_info "Deployed ${NF_DEPLOY_WRITTEN} file(s); ${NF_DEPLOY_UNCHANGED} already current."
  fi

  if [[ ${#NF_DEPLOY_BACKUPS_PENDING[@]} -eq 0 ]]; then
    return 0
  fi

  log_warn "Your edits to ${#NF_DEPLOY_BACKUPS_PENDING[@]} file(s) were preserved before replacement:"
  for entry in ${NF_DEPLOY_BACKUPS_PENDING[@]+"${NF_DEPLOY_BACKUPS_PENDING[@]}"}; do
    log_warn "  ${entry}"
  done
  log_warn "Those changes were NOT carried forward. Re-apply anything you still want."
  NF_DEPLOY_BACKUPS_PENDING=()
}

# Entries the framework writes into the author's project configuration and may
# therefore rewrite or withdraw. Anything else in that file belongs to the
# author and survives every deployment.
NF_DEPLOY_OWNED_MCP='["graphiti-memory"]'
NF_DEPLOY_OWNED_PERMISSION_REGIONS='["canon","lore","manuscript","outline"]'
NF_DEPLOY_OWNED_PERMISSION_SHELL='["git commit","git commit *","git -C * commit *"]'

nf_merge_config() {
  local generated="$1"
  local existing="$2"
  local out="$3"

  jq -n \
    --slurpfile gen "$generated" \
    --slurpfile cur "$existing" \
    --argjson owned "$NF_DEPLOY_OWNED_MCP" \
    --argjson owned_regions "$NF_DEPLOY_OWNED_PERMISSION_REGIONS" \
    --argjson owned_shell "$NF_DEPLOY_OWNED_PERMISSION_SHELL" '
      def framework_permission:
        . as $rule
        | (($rule.action == "shell"
            and $rule.effect == "deny"
            and (($owned_shell | index($rule.resource)) != null))
           or (((($rule.action == "read" and $rule.effect == "allow")
                 or ($rule.action == "edit" and $rule.effect == "deny")))
               and (($owned_regions | any(. as $region
                 | ($rule.resource | test("(^|/)" + $region + "/\\*$")))))
              ));
      ($gen[0]) as $g
      | ($cur[0]) as $c
      | $c
      | (if ($g | has("$schema"))
         then if $g["$schema"] == null then del(.["$schema"])
              else .["$schema"] = $g["$schema"] end
         elif ((has("$schema")) and .["$schema"] == null)
         then del(.["$schema"])
         else . end)
      | .mcp = (
          ((.mcp // {}) | with_entries(select(.key as $k | ($owned | index($k)) | not)))
          + (($g.mcp // {}) | with_entries(select(.key as $k | ($owned | index($k)))))
        )
      | if ($g | has("permissions"))
        then .permissions = (
          ((.permissions // []) | map(select((framework_permission) | not)))
          + ($g.permissions // [])
        )
        else . end
    ' > "$out"
}

# Install the generated project configuration without discarding author
# entries. A file this process cannot parse is backed up and replaced rather
# than guessed at, because a partially understood merge is worse than an
# honest report.
nf_deploy_config() {
  local generated="$1"
  local target_root="$2"
  local rel="$3"
  local dst="${target_root}/${rel}"
  local merged backup sum

  merged="${generated}.merged"

  # A first install still passes through the formatter, so the file written
  # now is byte-identical to what the next merge would produce. Skipping that
  # made every upgrade rewrite the configuration once for no reason.
  if [[ ! -f "$dst" ]]; then
    if command -v jq > /dev/null 2>&1 && jq . "$generated" > "$merged" 2>/dev/null; then
      mv -f "$merged" "$generated" || return 1
    else
      rm -f "$merged"
    fi
    nf_deploy_file "$generated" "$target_root" "$rel"
    return $?
  fi

  if ! command -v jq > /dev/null 2>&1 || ! nf_merge_config "$generated" "$dst" "$merged"; then
    rm -f "$merged"
    backup="$(nf_backup_path "$target_root" "$rel")"
    mkdir -p "$(dirname "$backup")" || return 1
    cp "$dst" "$backup" || return 1
    NF_DEPLOY_BACKED_UP+=("${rel} -> ${backup} (could not be merged)")
    cp "$generated" "$dst" || return 1
    NF_DEPLOY_WRITTEN=$((NF_DEPLOY_WRITTEN + 1))
    sum="$(nf_sha256 "$dst")" || return 1
    nf_manifest_record "$target_root" "$rel" "$sum"
    return $?
  fi

  if cmp -s "$merged" "$dst"; then
    rm -f "$merged"
    NF_DEPLOY_UNCHANGED=$((NF_DEPLOY_UNCHANGED + 1))
    sum="$(nf_sha256 "$dst")" || return 1
    nf_manifest_record "$target_root" "$rel" "$sum"
    return $?
  fi

  if nf_file_is_author_modified "$target_root" "$rel"; then
    backup="$(nf_backup_path "$target_root" "$rel")"
    mkdir -p "$(dirname "$backup")" || return 1
    cp "$dst" "$backup" || return 1
    NF_DEPLOY_BACKED_UP+=("${rel} -> ${backup}")
  fi

  mv -f "$merged" "$dst" || return 1
  NF_DEPLOY_WRITTEN=$((NF_DEPLOY_WRITTEN + 1))
  sum="$(nf_sha256 "$dst")" || return 1
  nf_manifest_record "$target_root" "$rel" "$sum"
}
