#!/usr/bin/env bash
# allow: SIZE_OK — the promotion transaction and its recovery state machine must share one owner.
# promotion.sh — verified staging-to-canon promotion, audit, and revert
# Sourced by the trusted promotion entry point and tests. Do not execute directly.
#
# Requires platform.sh, lifecycle.sh, findings.sh, ledger.sh, and confirm.sh.
# Artefacts use a six-column manifest.tsv: target, source, prior state, new state,
# superseded path, and finding identifier. Results use NF_PROMOTION_* globals.
# Commit failures report commit_failed and restore the repository index exactly.

# shellcheck disable=SC2034

NF_PROMOTION_STATE_DIR="${NF_PROMOTION_STATE_DIR:-${HOME}/.local/state/novel-forge/promotions}"
NF_PROMOTION_TRANSACTION_ID=""
NF_PROMOTION_ARTEFACT_HASH=""
NF_PROMOTION_COMMIT=""
NF_PROMOTION_FAIL_REASON=""
NF_PROMOTION_FAIL_DETAIL=""
NF_PROMOTION_REPOSITORY_STATE=""
NF_PROMOTION_HISTORY_TRANSACTION=""
NF_PROMOTION_HISTORY_SOURCE=""
NF_PROMOTION_HISTORY_TIMESTAMP=""
NF_PROMOTION_HISTORY_COMMIT=""
NF_PROMOTION_VALIDATION_REPORT=""

nf_region_absolute_path() {
  local series_dir="$1"
  local requested="$2"
  local path parent leaf link depth=0

  case "$requested" in
    /*) path="$requested" ;;
    *) path="${series_dir}/${requested}" ;;
  esac

  while [[ -L "$path" && $depth -lt 16 ]]; do
    parent="$(dirname "$path")"
    link="$(readlink "$path")" || return 1
    case "$link" in
      /*) path="$link" ;;
      *) path="${parent}/${link}" ;;
    esac
    depth=$((depth + 1))
  done
  [[ $depth -lt 16 ]] || return 1

  parent="$(dirname "$path")"
  leaf="$(basename "$path")"
  parent="$(cd -P "$parent" 2>/dev/null && pwd)" || return 1
  printf '%s/%s\n' "${parent%/}" "$leaf"
}

nf_region_path_is_canon() {
  local series_dir="$1"
  local requested="$2"
  local absolute region region_absolute

  absolute="$(nf_region_absolute_path "$series_dir" "$requested")" || return 1
  while IFS= read -r region; do
    [[ -n "$region" ]] || continue
    region_absolute="$(cd -P "${series_dir}/${region}" 2>/dev/null && pwd)" || continue
    case "$absolute" in
      "$region_absolute"|"${region_absolute}/"*) return 0 ;;
    esac
  done <<< "$(nf_canon_region_paths "$series_dir")"
  return 1
}

nf_region_reject_write() {
  local series_dir="$1"
  local requested="$2"
  local actor="${3:-agent}"
  local reason="direct canon-region writes are denied; use the promotion operation"

  if nf_region_path_is_canon "$series_dir" "$requested"; then
    nf_ledger_append_rejected "$series_dir" "$requested" "$actor" "$reason" || return 1
    NF_PROMOTION_FAIL_REASON="canon_write_denied"
    NF_PROMOTION_FAIL_DETAIL="$reason: ${requested}"
    return 1
  fi
  return 0
}

nf_promotion_fail() {
  NF_PROMOTION_FAIL_REASON="$1"
  NF_PROMOTION_FAIL_DETAIL="$2"
  return 1
}

nf_promotion_manifest_field() {
  local line="$1"
  local field="$2"

  printf '%s\n' "$line" | awk -F '\t' -v field="$field" '{print $field}'
}

nf_promotion_target_allowed() {
  local series_dir="$1"
  local target="$2"
  local remaining part current="$series_dir"

  case "$target" in
    ''|/*|*\\*|..|../*|*/..|*/../*|*//*|.forge/*) return 1 ;;
    canon/*|lore/*|manuscript/*|outline/*|*/manuscript/*|*/outline/*) ;;
    *) return 1 ;;
  esac

  remaining="$target"
  while [[ "$remaining" == */* ]]; do
    part="${remaining%%/*}"
    current="${current}/${part}"
    [[ -L "$current" ]] && return 1
    remaining="${remaining#*/}"
  done
  [[ ! -L "${current}/${remaining}" ]]
}

nf_promotion_validate_region_targets() {
  local series_dir="$1"
  local identifier="$2"
  local manifest="${series_dir}/.forge/staging/artefacts/${identifier}/manifest.tsv"
  local line target

  [[ -r "$manifest" ]] || return 1
  while IFS= read -r line; do
    target="$(nf_promotion_manifest_field "$line" 1)"
    if ! nf_promotion_target_allowed "$series_dir" "$target"; then
      nf_ledger_append_rejected "$series_dir" "$target" "agent" \
        "direct canon-region writes are denied; use the promotion operation" || return 1
      nf_promotion_fail "target_outside_canon" \
        "${target} is not a safe canon target; use the promotion operation" || return 1
    fi
  done < "$manifest"
}

nf_promotion_source_allowed() {
  local source="$1"

  case "$source" in
    ''|/*|*\\*|..|../*|*/..|*/../*|*//*) return 1 ;;
  esac
}

nf_promotion_artifact_hash() {
  local series_dir="$1"
  local identifier="$2"
  local artefact="${series_dir}/.forge/staging/artefacts/${identifier}"
  local aggregate file relative

  NF_PROMOTION_ARTEFACT_HASH=""
  [[ -d "$artefact" && ! -L "$artefact" ]] || return 1
  aggregate="$(mktemp "${TMPDIR:-/tmp}/novel-forge-artefact.XXXXXX")" || return 1
  while IFS= read -r file; do
    relative="${file#"$artefact"/}"
    printf '%s\t%s\n' "$relative" "$(nf_sha256 "$file")" >> "$aggregate" || {
      rm -f "$aggregate"
      return 1
    }
  done < <(find "$artefact" -type f -print | LC_ALL=C sort)
  NF_PROMOTION_ARTEFACT_HASH="$(nf_sha256 "$aggregate")"
  rm -f "$aggregate"
  [[ -n "$NF_PROMOTION_ARTEFACT_HASH" ]]
}

nf_promotion_validate_manifest() {
  local series_dir="$1"
  local identifier="$2"
  local artefact="${series_dir}/.forge/staging/artefacts/${identifier}"
  local manifest="${artefact}/manifest.tsv"
  local line target source prior new supersedes finding

  [[ -s "$manifest" ]] || nf_promotion_fail "invalid_artefact" "artefact ${identifier} has no manifest"
  while IFS= read -r line; do
    [[ "$(printf '%s\n' "$line" | awk -F '\t' '{print NF}')" -eq 6 ]] ||
      nf_promotion_fail "invalid_artefact" "manifest rows must have six tab-separated fields" || return 1
    target="$(nf_promotion_manifest_field "$line" 1)"
    source="$(nf_promotion_manifest_field "$line" 2)"
    prior="$(nf_promotion_manifest_field "$line" 3)"
    new="$(nf_promotion_manifest_field "$line" 4)"
    supersedes="$(nf_promotion_manifest_field "$line" 5)"
    finding="$(nf_promotion_manifest_field "$line" 6)"

    nf_promotion_target_allowed "$series_dir" "$target" || {
      nf_ledger_append_rejected "$series_dir" "$target" "agent" \
        "direct canon-region writes are denied; use the promotion operation" || return 1
      nf_promotion_fail "target_outside_canon" \
        "${target} is outside the canon region; use the promotion operation" || return 1
    }
    nf_promotion_source_allowed "$source" ||
      nf_promotion_fail "invalid_artefact" "unsafe artefact source path ${source}" || return 1
    [[ -f "${artefact}/${source}" && ! -L "${artefact}/${source}" ]] ||
      nf_promotion_fail "invalid_artefact" "artefact source ${source} is missing or symbolic" || return 1
    nf_lifecycle_transition_allowed "$prior" "$new" ||
      nf_promotion_fail "illegal_transition" "$NF_LIFECYCLE_REASON" || return 1
    [[ "$new" == "accepted" ]] ||
      nf_promotion_fail "invalid_artefact" "promotion targets must enter accepted state" || return 1

    if [[ -n "$supersedes" ]]; then
      nf_promotion_target_allowed "$series_dir" "$supersedes" ||
        nf_promotion_fail "target_outside_canon" "superseded path ${supersedes} is outside canon" || return 1
      [[ -f "${series_dir}/${supersedes}" ]] ||
        nf_promotion_fail "invalid_artefact" "superseded document ${supersedes} does not exist" || return 1
    fi
    if [[ -n "$finding" ]]; then
      [[ -f "${series_dir}/.forge/staging/findings/${finding}.json" ]] ||
        nf_promotion_fail "invalid_artefact" "finding ${finding} does not exist" || return 1
    fi
  done < "$manifest"
}

nf_promotion_validate_artifact() {
  local series_dir="$1"
  local identifier="$2"
  local receipt

  NF_PROMOTION_FAIL_REASON=""
  NF_PROMOTION_FAIL_DETAIL=""
  case "$identifier" in
    ''|*[!A-Za-z0-9._-]*) return 1 ;;
  esac
  nf_promotion_validate_manifest "$series_dir" "$identifier" || return 1
  nf_promotion_artifact_hash "$series_dir" "$identifier" || return 1

  umask 077
  mkdir -p "${NF_PROMOTION_STATE_DIR}/validated" || return 1
  receipt="${NF_PROMOTION_STATE_DIR}/validated/${identifier}.receipt"
  printf '%s\n' "$NF_PROMOTION_ARTEFACT_HASH" > "$receipt" || return 1
  chmod 600 "$receipt"
}

nf_promotion_validation_current() {
  local series_dir="$1"
  local identifier="$2"
  local receipt="${NF_PROMOTION_STATE_DIR}/validated/${identifier}.receipt"
  local recorded

  [[ -r "$receipt" ]] ||
    nf_promotion_fail "artefact_not_validated" "artefact ${identifier} has not passed validation" || return 1
  recorded="$(< "$receipt")"
  nf_promotion_artifact_hash "$series_dir" "$identifier" || return 1
  [[ "$recorded" == "$NF_PROMOTION_ARTEFACT_HASH" ]] ||
    nf_promotion_fail "artefact_changed" "artefact ${identifier} changed after validation"
}

nf_promotion_set_status() {
  local path="$1"
  local state="$2"
  local superseded_by="$3"
  local temporary="${path}.status.$$"

  awk -v state="$state" -v superseded_by="$superseded_by" '
    NR == 1 && $0 == "---" { front = 1; print; next }
    front && !closed && /^status:[[:space:]]*/ {
      print "status: " state
      found_status = 1
      next
    }
    front && !closed && /^superseded_by:[[:space:]]*/ {
      if (superseded_by != "") print "superseded_by: " superseded_by
      found_link = 1
      next
    }
    front && !closed && $0 == "---" {
      if (!found_status) print "status: " state
      if (superseded_by != "" && !found_link) print "superseded_by: " superseded_by
      closed = 1
      print
      next
    }
    { print }
    END { if (!front || !closed) exit 1 }
  ' "$path" > "$temporary" || {
    rm -f "$temporary"
    return 1
  }
  mv "$temporary" "$path"
}

nf_promotion_acquire_lock() {
  local series_dir="$1"
  local lock="${series_dir}/.forge/promotion.lock"
  local owner=""

  # mkdir also fails when .forge itself is missing, which is the ordinary
  # state of a series nothing has been staged into yet. Reporting that as
  # contention sent a reader hunting for a lock holder that cannot exist.
  if [[ ! -d "${series_dir}/.forge" ]]; then
    nf_promotion_fail "series_not_staged" \
      "${series_dir} has no .forge directory yet, so nothing has been staged for it"
    return 1
  fi

  if ! mkdir "$lock" 2>/dev/null; then
    [[ -r "${lock}/pid" ]] && owner="$(< "${lock}/pid")"
    if [[ "$owner" =~ ^[0-9]+$ ]] && ! kill -0 "$owner" 2>/dev/null; then
      rm -f "${lock}/pid"
      rmdir "$lock" 2>/dev/null || return 1
      mkdir "$lock" 2>/dev/null || return 1
    else
      nf_promotion_fail "promotion_busy" "another promotion owns ${lock}"
      return 1
    fi
  fi
  printf '%s\n' "$$" > "${lock}/pid"
}

nf_promotion_release_lock() {
  local series_dir="$1"
  local lock="${series_dir}/.forge/promotion.lock"

  rm -f "${lock}/pid"
  rmdir "$lock" 2>/dev/null || true
}

nf_promotion_restore_transaction() {
  local series_dir="$1"
  local transaction="$2"
  local target destination temporary token audit git_dir

  if [[ -f "${transaction}/applied.paths" ]]; then
    while IFS= read -r target; do
      [[ -n "$target" ]] || continue
      if [[ -f "${transaction}/backup/${target}" ]]; then
        mkdir -p "$(dirname "${series_dir}/${target}")"
        temporary="${series_dir}/${target}.restore.$$"
        cp "${transaction}/backup/${target}" "$temporary" || {
          rm -f "$temporary"
          return 1
        }
        mv "$temporary" "${series_dir}/${target}" || {
          rm -f "$temporary"
          return 1
        }
      elif [[ -f "${transaction}/absent/${target}" && -e "${series_dir}/${target}" ]]; then
        destination="${transaction}/rolled-back/${target}"
        mkdir -p "$(dirname "$destination")"
        mv "${series_dir}/${target}" "$destination" || return 1
      fi
    done < "${transaction}/applied.paths"
  fi

  if [[ -f "${transaction}/resolved.paths" ]]; then
    while IFS= read -r destination; do
      [[ -e "$destination" ]] || continue
      target="${transaction}/rolled-back-resolutions/$(basename "$destination")"
      mkdir -p "$(dirname "$target")"
      mv "$destination" "$target" || return 1
    done < "${transaction}/resolved.paths"
  fi

  # Rolling the ledger back to a shorter earlier state is indistinguishable from
  # truncating it, so the seal has to be rewritten here. Without that, a rolled
  # back series can never be read or appended to again.
  if [[ -f "${transaction}/lifecycle.before" ]]; then
    temporary="${series_dir}/.forge/lifecycle.jsonl.restore.$$"
    cp "${transaction}/lifecycle.before" "$temporary" || {
      rm -f "$temporary"
      return 1
    }
    mv "$temporary" "${series_dir}/.forge/lifecycle.jsonl" || {
      rm -f "$temporary"
      return 1
    }
    nf_ledger_write_seal "$series_dir" || return 1
  elif [[ -f "${transaction}/lifecycle.absent" && -e "${series_dir}/.forge/lifecycle.jsonl" ]]; then
    destination="${transaction}/rolled-back/lifecycle.jsonl"
    mkdir -p "$(dirname "$destination")"
    mv "${series_dir}/.forge/lifecycle.jsonl" "$destination" || return 1
    if [[ -f "$(nf_ledger_seal_path "$series_dir")" ]]; then
      mv "$(nf_ledger_seal_path "$series_dir")" "${transaction}/rolled-back/lifecycle.seal" || return 1
    fi
  fi

  audit="${series_dir}/.forge/promotions/$(basename "$transaction").jsonl"
  if [[ -e "$audit" ]]; then
    destination="${transaction}/rolled-back/promotion.jsonl"
    mkdir -p "$(dirname "$destination")"
    mv "$audit" "$destination" || return 1
  fi

  if [[ -f "${transaction}/index.before" || -f "${transaction}/index.absent" ]]; then
    git_dir="$(git -C "$series_dir" rev-parse --absolute-git-dir)" || return 1
    nf_promotion_restore_index "${git_dir}/index" \
      "${transaction}/index.before" "${transaction}/index.absent" || return 1
  fi

  if [[ -r "${transaction}/confirmation.token" ]]; then
    token="$(< "${transaction}/confirmation.token")"
    nf_confirmation_reopen "$token" || return 1
  fi
}

nf_promotion_describe_repository_state() {
  local series_dir="$1"
  local transaction="$2"
  local target prior new finding supersedes expected current
  local total=0 pre=0 post=0 other=0

  NF_PROMOTION_REPOSITORY_STATE="indeterminate file set"
  [[ -r "${transaction}/work.tsv" ]] || return 0
  while IFS='|' read -r target prior new finding supersedes; do
    total=$((total + 1))
    expected="$(awk -F '\t' -v path="$target" '$1 == path {print $2}' "${transaction}/verified.tsv")"
    current=""
    [[ -f "${series_dir}/${target}" ]] && current="$(nf_sha256 "${series_dir}/${target}")"
    if [[ -f "${transaction}/backup/${target}" ]] &&
       [[ "$current" == "$(nf_sha256 "${transaction}/backup/${target}")" ]]; then
      pre=$((pre + 1))
    elif [[ -f "${transaction}/absent/${target}" && ! -e "${series_dir}/${target}" ]]; then
      pre=$((pre + 1))
    elif [[ -n "$expected" && "$current" == "$expected" ]]; then
      post=$((post + 1))
    else
      other=$((other + 1))
    fi
  done < "${transaction}/work.tsv"

  if [[ $total -gt 0 && $pre -eq $total ]]; then
    NF_PROMOTION_REPOSITORY_STATE="complete pre-promotion file set with transaction metadata still pending"
  elif [[ $total -gt 0 && $post -eq $total ]]; then
    NF_PROMOTION_REPOSITORY_STATE="complete post-promotion file set without a completed promotion commit"
  elif [[ $other -gt 0 ]]; then
    NF_PROMOTION_REPOSITORY_STATE="indeterminate file set containing content outside the verified pre/post states"
  else
    NF_PROMOTION_REPOSITORY_STATE="mixed pre- and post-promotion file set"
  fi
}

nf_promotion_recover() {
  local series_dir="$1"
  local transactions="${series_dir}/.forge/transactions"
  local recovered="${series_dir}/.forge/recovered"
  local transaction destination expected_subject committed_subject

  [[ -d "$transactions" ]] || return 0
  for transaction in "$transactions"/*; do
    [[ -d "$transaction" ]] || continue
    expected_subject=""
    committed_subject=""
    [[ -r "${transaction}/commit.subject" ]] && expected_subject="$(< "${transaction}/commit.subject")"
    if [[ -n "$expected_subject" ]]; then
      committed_subject="$(git -C "$series_dir" log --format='%s' --fixed-strings \
        --grep="$expected_subject" -n 1)" || return 1
    else
      committed_subject="$(git -C "$series_dir" log --format='%s' \
        --grep="^Promote transaction $(basename "$transaction") from artefact " -n 1)" || return 1
    fi
    if [[ -n "$committed_subject" &&
          ( -z "$expected_subject" || "$committed_subject" == "$expected_subject" ) ]]; then
      destination="${series_dir}/.forge/completed/$(basename "$transaction")"
      mkdir -p "$(dirname "$destination")"
      mv "$transaction" "$destination" || return 1
      continue
    fi
    if ! nf_promotion_restore_transaction "$series_dir" "$transaction"; then
      nf_promotion_describe_repository_state "$series_dir" "$transaction"
      nf_promotion_fail "recovery_failed" \
        "automatic recovery failed; repository has a ${NF_PROMOTION_REPOSITORY_STATE}; transaction remains at ${transaction}; do not edit affected paths and rerun promotion after correcting the filesystem error"
      return 1
    fi
    mkdir -p "$recovered"
    destination="${recovered}/$(basename "$transaction")"
    [[ ! -e "$destination" ]] || destination="${destination}.$(nf_new_job_id)"
    mv "$transaction" "$destination" || return 1
  done
}

# Recovery is part of opening the promotion subsystem, not only of starting a
# new write. Callers that only inspect findings still acquire the same lock and
# restore any interrupted transaction before exposing the series state.
nf_promotion_initialize() {
  local series_dir="$1"

  nf_promotion_acquire_lock "$series_dir" || return 1
  if ! nf_promotion_recover "$series_dir"; then
    nf_promotion_release_lock "$series_dir"
    return 1
  fi
  nf_promotion_release_lock "$series_dir"
}

nf_promotion_prepare_transaction() {
  local series_dir="$1"
  local identifier="$2"
  local transaction="$3"
  local artefact="${series_dir}/.forge/staging/artefacts/${identifier}"
  local line target source prior new supersedes finding staged superseded_staged

  mkdir -p "${transaction}/new" "${transaction}/backup" "${transaction}/absent" || return 1
  : > "${transaction}/work.tsv"
  : > "${transaction}/applied.paths"
  if [[ -f "${series_dir}/.forge/lifecycle.jsonl" ]]; then
    cp "${series_dir}/.forge/lifecycle.jsonl" "${transaction}/lifecycle.before" || return 1
  else
    : > "${transaction}/lifecycle.absent" || return 1
  fi

  while IFS= read -r line; do
    target="$(nf_promotion_manifest_field "$line" 1)"
    source="$(nf_promotion_manifest_field "$line" 2)"
    prior="$(nf_promotion_manifest_field "$line" 3)"
    new="$(nf_promotion_manifest_field "$line" 4)"
    supersedes="$(nf_promotion_manifest_field "$line" 5)"
    finding="$(nf_promotion_manifest_field "$line" 6)"
    staged="${transaction}/new/${target}"
    mkdir -p "$(dirname "$staged")"
    cp "${artefact}/${source}" "$staged" || return 1
    nf_promotion_set_status "$staged" "$new" "" || return 1
    printf '%s|%s|%s|%s|%s\n' "$target" "$prior" "$new" "$finding" "" >> "${transaction}/work.tsv"

    if [[ -n "$supersedes" ]]; then
      superseded_staged="${transaction}/new/${supersedes}"
      mkdir -p "$(dirname "$superseded_staged")"
      cp "${series_dir}/${supersedes}" "$superseded_staged" || return 1
      nf_promotion_set_status "$superseded_staged" "superseded" "$target" || return 1
      printf '%s|%s|%s|%s|%s\n' "$supersedes" "accepted" "superseded" "" "$target" >> "${transaction}/work.tsv"
    fi
  done < "${artefact}/manifest.tsv"

  while IFS='|' read -r target prior new finding supersedes; do
    staged="${transaction}/new/${target}"
    [[ -f "$staged" ]] || return 1
    printf '%s\t%s\n' "$target" "$(nf_sha256 "$staged")" >> "${transaction}/verified.tsv" || return 1
    if [[ -e "${series_dir}/${target}" ]]; then
      mkdir -p "${transaction}/backup/$(dirname "$target")"
      cp "${series_dir}/${target}" "${transaction}/backup/${target}" || return 1
    else
      mkdir -p "${transaction}/absent/$(dirname "$target")"
      : > "${transaction}/absent/${target}"
    fi
  done < "${transaction}/work.tsv"
}

# Refuses to overwrite canon that has drifted from what the ledger recorded.
# A target the ledger has never seen is new content and is left alone; a
# target the ledger knows, whose bytes no longer match, was changed by
# something other than a promotion, and writing over it would destroy that
# change with no record it ever existed.
#
# This compares content only, and deliberately does not call
# nf_ledger_reconcile: that function also compares the document's declared
# state, and the state in a work row is the artefact's claim about what it
# supersedes rather than the live document's own. Feeding it that value
# reports a disagreement on every legitimate second promotion of a path.
# Whether the declared states agree is already settled by
# nf_promotion_validate_manifest.
nf_promotion_reconcile_targets() {
  local series_dir="$1"
  local transaction="$2"
  local target prior new finding supersedes current

  while IFS='|' read -r target prior new finding supersedes; do
    [[ -n "$target" ]] || continue
    [[ -f "${series_dir}/${target}" ]] || continue
    nf_ledger_latest_for_path "$series_dir" "$target" || continue
    [[ -n "$NF_LEDGER_LATEST_HASH" ]] || continue

    current="$(nf_sha256 "${series_dir}/${target}")" || {
      nf_promotion_fail "target_unreadable" "could not hash ${target} to compare it against the lifecycle ledger"
      return 1
    }
    if [[ "$current" != "$NF_LEDGER_LATEST_HASH" ]]; then
      nf_promotion_fail "target_drifted" \
        "${target} has changed since the lifecycle ledger recorded it; promoting over it would discard that change"
      return 1
    fi
  done < "${transaction}/work.tsv"
}

nf_promotion_build_validation_root() {
  local series_dir="$1"
  local transaction="$2"
  local root="${transaction}/validate"
  local entry name target prior new finding supersedes

  [[ -n "$transaction" && "$root" == "${transaction}/validate" ]] || return 1
  rm -rf "$root" || return 1
  mkdir -p "$root" || return 1

  for entry in "${series_dir}"/* "${series_dir}"/.[!.]*; do
    [[ -e "$entry" ]] || continue
    name="$(basename "$entry")"
    case "$name" in
      .forge | .git) continue ;;
    esac
    cp -R "$entry" "${root}/${name}" || return 1
  done

  while IFS='|' read -r target prior new finding supersedes; do
    mkdir -p "$(dirname "${root}/${target}")" || return 1
    cp "${transaction}/new/${target}" "${root}/${target}" || return 1
  done < "${transaction}/work.tsv"
}

nf_promotion_validate_staged() {
  local series_dir="$1"
  local transaction="$2"
  local target prior new finding supersedes staged report status

  NF_PROMOTION_VALIDATION_REPORT=""
  [[ -x "${NF_VALIDATOR_BIN:-}" ]] ||
    nf_promotion_fail "validator_unavailable" "the manuscript validator is required for promotion" || return 1

  # The validator resolves a chapter against the series manifest above it and
  # checks chapter sequencing across the whole book. Pointing it at the bare
  # staged copy reports a missing manifest and absent sibling chapters, so the
  # proposed post-promotion tree is assembled and validated instead.
  nf_promotion_build_validation_root "$series_dir" "$transaction" ||
    nf_promotion_fail "validation_root_failed" \
      "could not assemble the proposed series state for validation" || return 1

  while IFS='|' read -r target prior new finding supersedes; do
    staged="${transaction}/validate/${target}"
    report="${transaction}/validator-$(printf '%s' "$target" | tr '/ ' '__').json"
    status=0
    "${NF_VALIDATOR_BIN}" --format json "$staged" > "$report" || status=$?
    case "$status" in
      0) ;;
      3)
        NF_PROMOTION_VALIDATION_REPORT="${NF_PROMOTION_VALIDATION_REPORT}${NF_PROMOTION_VALIDATION_REPORT:+ }${report}"
        ;;
      1)
        NF_PROMOTION_VALIDATION_REPORT="$report"
        nf_promotion_fail "validator_violation" \
          "the staged artefact violates manuscript invariants; promotion refused; report: ${report}" || return 1
        ;;
      *)
        nf_promotion_fail "validator_failed" \
          "the manuscript validator could not validate ${target}; promotion refused" || return 1
        ;;
    esac
  done < "${transaction}/work.tsv"
}

nf_promotion_install_transaction() {
  local series_dir="$1"
  local transaction="$2"
  local target prior new finding supersedes staged expected destination

  # Portable shell cannot atomically rename N files into existing directories.
  # This is a recoverable transaction: phase plus backups make any exposed
  # mixed state unambiguous, and the next promotion restores the full pre-state.
  printf '%s\n' "applying" > "${transaction}/phase"
  while IFS='|' read -r target prior new finding supersedes; do
    staged="${transaction}/new/${target}"
    expected="$(awk -F '\t' -v path="$target" '$1 == path {print $2}' "${transaction}/verified.tsv")"
    if [[ "$expected" == "absent" ]]; then
      [[ -f "${transaction}/new-absent/${target}" ]] ||
        nf_promotion_fail "verification_failed" "missing staged absence marker for ${target}" || return 1
    else
      [[ -f "$staged" && "$(nf_sha256 "$staged")" == "$expected" ]] ||
        nf_promotion_fail "verification_failed" "staged content changed for ${target}" || return 1
    fi
    printf '%s\n' "$target" >> "${transaction}/applied.paths" || return 1
    if [[ "$expected" == "absent" ]]; then
      if [[ -e "${series_dir}/${target}" ]]; then
        destination="${transaction}/removed/${target}"
        mkdir -p "$(dirname "$destination")" || return 1
        if ! mv "${series_dir}/${target}" "$destination"; then
          nf_promotion_fail "write_failed" "failed to remove ${target}"
          return 1
        fi
      fi
    else
      mkdir -p "$(dirname "${series_dir}/${target}")" || return 1
      if ! mv "$staged" "${series_dir}/${target}"; then
        nf_promotion_fail "write_failed" "failed to install ${target}"
        return 1
      fi
    fi
  done < "${transaction}/work.tsv"
}

nf_promotion_append_ledger() {
  local series_dir="$1"
  local identifier="$2"
  local token="$3"
  local transaction="$4"
  local target prior new finding supersedes

  while IFS='|' read -r target prior new finding supersedes; do
    NF_LEDGER_DOCUMENT_PATH="$target"
    NF_LEDGER_CONTENT_HASH="$(nf_sha256 "${series_dir}/${target}")" || return 1
    NF_LEDGER_PRIOR_STATE="$prior"
    NF_LEDGER_NEW_STATE="$new"
    NF_LEDGER_ACTOR="author"
    NF_LEDGER_CONFIRMATION_REF="$token"
    NF_LEDGER_TRANSACTION_ID="$(basename "$transaction")"
    NF_LEDGER_SOURCE_ARTEFACT="$identifier"
    NF_LEDGER_SUPERSEDED_BY="$supersedes"
    nf_ledger_append "$series_dir" || return 1
  done < "${transaction}/work.tsv"
}

nf_promotion_write_audit() {
  local series_dir="$1"
  local identifier="$2"
  local transaction="$3"
  local audit_dir="${series_dir}/.forge/promotions"
  local audit
  local timestamp target prior new finding supersedes

  audit="${audit_dir}/$(basename "$transaction").jsonl"
  nf_ledger_require_utf8 "$(basename "$transaction")" "$identifier" || return 1
  while IFS='|' read -r target prior new finding supersedes; do
    nf_ledger_require_utf8 "$target" "$prior" "$new" || return 1
  done < "${transaction}/work.tsv"
  mkdir -p "$audit_dir" || return 1
  timestamp="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  : > "$audit"
  while IFS='|' read -r target prior new finding supersedes; do
    printf '{"transaction_id":"%s","source_artefact":"%s","timestamp":"%s","path":"%s","prior_state":"%s","new_state":"%s"}\n' \
      "$(nf_ledger_json_escape "$(basename "$transaction")")" \
      "$(nf_ledger_json_escape "$identifier")" "$timestamp" \
      "$(nf_ledger_json_escape "$target")" "$prior" "$new" >> "$audit" || return 1
  done < "${transaction}/work.tsv"
}

nf_promotion_restore_index() {
  local index="$1"
  local backup="$2"
  local absent="$3"

  if [[ -f "$backup" ]]; then
    cp "$backup" "$index"
  elif [[ -f "$absent" ]]; then
    rm -f "$index"
  fi
}

nf_promotion_commit() {
  local series_dir="$1"
  local identifier="$2"
  local transaction="$3"
  local target prior new finding supersedes git_dir index index_backup noun subject count=0
  local promoted=0
  local -a paths

  while IFS='|' read -r target prior new finding supersedes; do
    paths[count]="$target"
    count=$((count + 1))
  done < "${transaction}/work.tsv"
  promoted=$count
  paths[count]=".forge/lifecycle.jsonl"
  count=$((count + 1))
  paths[count]=".forge/lifecycle.seal"
  count=$((count + 1))
  paths[count]=".forge/promotions/$(basename "$transaction").jsonl"

  git_dir="$(git -C "$series_dir" rev-parse --absolute-git-dir)" ||
    nf_promotion_fail "commit_failed" "could not locate the repository index" || return 1
  index="${git_dir}/index"
  index_backup="${transaction}/index.before"
  if [[ -e "$index" ]]; then
    cp "$index" "$index_backup" ||
      nf_promotion_fail "commit_failed" "could not preserve the repository index" || return 1
  else
    : > "${transaction}/index.absent"
  fi

  if ! git -C "$series_dir" add -- "${paths[@]}"; then
    nf_promotion_restore_index "$index" "$index_backup" "${transaction}/index.absent" ||
      nf_promotion_fail "commit_failed" "could not restore the repository index" || return 1
    nf_promotion_fail "commit_failed" "could not stage promotion $(basename "$transaction")"
    return 1
  fi

  noun="files"
  [[ "$promoted" -eq 1 ]] && noun="file"
  subject="Promote transaction $(basename "$transaction") from artefact ${identifier} (${promoted} ${noun})"
  printf '%s\n' "$subject" > "${transaction}/commit.subject" ||
    nf_promotion_fail "commit_failed" "could not journal the promotion commit subject" || return 1
  if ! git -C "$series_dir" -c commit.gpgsign=false commit --only -m \
    "$subject" \
    -- "${paths[@]}"; then
    nf_promotion_restore_index "$index" "$index_backup" "${transaction}/index.absent" ||
      nf_promotion_fail "commit_failed" "could not restore the repository index" || return 1
    nf_promotion_fail "commit_failed" "could not commit promotion $(basename "$transaction")"
    return 1
  fi
  rm -f "$index_backup" "${transaction}/index.absent"
  NF_PROMOTION_COMMIT="$(git -C "$series_dir" rev-parse HEAD)"
}

nf_promotion_resolve_findings() {
  local series_dir="$1"
  local transaction="$2"
  local target prior new finding supersedes resolution

  while IFS='|' read -r target prior new finding supersedes; do
    [[ -n "$finding" ]] || continue
    resolution="${series_dir}/.forge/staging/findings/${finding}.resolved.json"
    printf '%s\n' "$resolution" >> "${transaction}/resolved.paths" || return 1
    nf_mark_finding_resolved "${series_dir}/.forge/staging" "$finding" "$(basename "$transaction")" || return 1
  done < "${transaction}/work.tsv"
}

nf_promote() {
  local series_dir="$1"
  local identifier="$2"
  local token="$3"
  local validation_request="${4:-}"
  local transaction completed failed_reason failed_detail

  NF_PROMOTION_TRANSACTION_ID=""
  NF_PROMOTION_COMMIT=""
  NF_PROMOTION_FAIL_REASON=""
  NF_PROMOTION_FAIL_DETAIL=""
  NF_PROMOTION_REPOSITORY_STATE=""
  if [[ "$validation_request" == "--skip-validation" || "${NF_SKIP_VALIDATION:-false}" == true ]]; then
    nf_promotion_fail "validation_required" "promotion cannot skip manuscript validation"
    return 1
  fi
  nf_promotion_acquire_lock "$series_dir" || return 1
  nf_promotion_recover "$series_dir" || {
    nf_promotion_release_lock "$series_dir"
    return 1
  }
  nf_promotion_validation_current "$series_dir" "$identifier" || {
    nf_promotion_release_lock "$series_dir"
    return 1
  }
  nf_promotion_validate_region_targets "$series_dir" "$identifier" || {
    nf_promotion_release_lock "$series_dir"
    return 1
  }
  nf_confirmation_claim "$token" "$identifier" "$NF_PROMOTION_ARTEFACT_HASH" || {
    NF_PROMOTION_FAIL_REASON="$NF_CONFIRMATION_FAIL_REASON"
    NF_PROMOTION_FAIL_DETAIL="$NF_CONFIRMATION_FAIL_DETAIL"
    nf_promotion_release_lock "$series_dir"
    return 1
  }

  NF_PROMOTION_TRANSACTION_ID="$(nf_new_job_id)"
  transaction="${series_dir}/.forge/transactions/${NF_PROMOTION_TRANSACTION_ID}"
  mkdir -p "$transaction" || {
    nf_promotion_release_lock "$series_dir"
    nf_confirmation_release "$token"
    return 1
  }
  printf '%s\n' "$token" > "${transaction}/confirmation.token" || {
    nf_promotion_release_lock "$series_dir"
    nf_confirmation_release "$token"
    return 1
  }

  if ! nf_promotion_prepare_transaction "$series_dir" "$identifier" "$transaction" ||
     ! nf_promotion_validate_staged "$series_dir" "$transaction" ||
     ! nf_promotion_reconcile_targets "$series_dir" "$transaction" ||
     ! nf_promotion_install_transaction "$series_dir" "$transaction" ||
     ! nf_promotion_resolve_findings "$series_dir" "$transaction" ||
     ! nf_promotion_append_ledger "$series_dir" "$identifier" "$token" "$transaction" ||
     ! nf_promotion_write_audit "$series_dir" "$identifier" "$transaction" ||
     ! nf_confirmation_finalize "$token" ||
     ! nf_promotion_commit "$series_dir" "$identifier" "$transaction"; then
    [[ -n "$NF_PROMOTION_FAIL_REASON" ]] || nf_promotion_fail "promotion_failed" "promotion ${NF_PROMOTION_TRANSACTION_ID} failed"
    failed_reason="$NF_PROMOTION_FAIL_REASON"
    failed_detail="$NF_PROMOTION_FAIL_DETAIL"
    if ! nf_promotion_restore_transaction "$series_dir" "$transaction"; then
      nf_promotion_describe_repository_state "$series_dir" "$transaction"
      NF_PROMOTION_FAIL_REASON="rollback_failed"
      NF_PROMOTION_FAIL_DETAIL="promotion failed (${failed_reason}: ${failed_detail}); rollback also failed; repository has a ${NF_PROMOTION_REPOSITORY_STATE}; transaction remains at ${transaction}; do not edit affected paths and rerun promotion after correcting the filesystem error"
      nf_promotion_release_lock "$series_dir"
      return 1
    fi
    NF_PROMOTION_FAIL_REASON="$failed_reason"
    NF_PROMOTION_FAIL_DETAIL="$failed_detail"
    nf_promotion_release_lock "$series_dir"
    return 1
  fi

  printf '%s\n' "complete" > "${transaction}/phase" || {
    nf_promotion_fail "completion_failed" "promotion committed, but its completion marker could not be written; rerun promotion to recover ${transaction}"
    nf_promotion_release_lock "$series_dir"
    return 1
  }
  completed="${series_dir}/.forge/completed"
  mkdir -p "$completed" || {
    nf_promotion_fail "completion_failed" "promotion committed, but completed transaction storage could not be created; rerun promotion to recover ${transaction}"
    nf_promotion_release_lock "$series_dir"
    return 1
  }
  mv "$transaction" "${completed}/${NF_PROMOTION_TRANSACTION_ID}" || {
    nf_promotion_fail "completion_failed" "promotion committed, but its transaction record remains at ${transaction}; rerun promotion to recover it"
    nf_promotion_release_lock "$series_dir"
    return 1
  }
  nf_promotion_release_lock "$series_dir"
}

nf_promotion_history() {
  local series_dir="$1"
  local target_path="$2"
  local entry commit subject transaction audit line path

  NF_PROMOTION_HISTORY_TRANSACTION=""
  NF_PROMOTION_HISTORY_SOURCE=""
  NF_PROMOTION_HISTORY_TIMESTAMP=""
  NF_PROMOTION_HISTORY_COMMIT=""
  while IFS=$'\t' read -r commit subject; do
    transaction="$(printf '%s\n' "$subject" | awk '{print $3}')"
    audit="${series_dir}/.forge/promotions/${transaction}.jsonl"
    [[ -r "$audit" ]] || continue
    while IFS= read -r line; do
      path="$(nf_ledger_json_value "$line" path)" || continue
      [[ "$path" == "$target_path" ]] || continue
      NF_PROMOTION_HISTORY_TRANSACTION="$transaction"
      NF_PROMOTION_HISTORY_SOURCE="$(nf_ledger_json_value "$line" source_artefact)"
      NF_PROMOTION_HISTORY_TIMESTAMP="$(nf_ledger_json_value "$line" timestamp)"
      NF_PROMOTION_HISTORY_COMMIT="$commit"
      return 0
    done < "$audit"
  done < <(git -C "$series_dir" log --format='%H%x09%s' --grep='^Promote transaction ')
  nf_promotion_fail "history_not_found" "no promotion introduced ${target_path}"
}

nf_promotion_revert_conflict() {
  local series_dir="$1"
  local transaction="$2"
  local commit="$3"
  local audit="${series_dir}/.forge/promotions/${transaction}.jsonl"
  local line path conflict subject conflicting_transaction

  while IFS= read -r line; do
    path="$(nf_ledger_json_value "$line" path)" || continue
    conflict="$(git -C "$series_dir" log "${commit}..HEAD" --format='%H%x09%s' \
      --grep='^Promote transaction ' -- "$path" | awk 'NR == 1 {print; exit}')"
    [[ -z "$conflict" ]] && continue
    subject="${conflict#*$'\t'}"
    conflicting_transaction="$(printf '%s\n' "$subject" | awk '{print $3}')"
    nf_promotion_fail "revert_conflict" "later promotion ${conflicting_transaction} modified ${path}"
    return 1
  done < "$audit"
}

nf_promotion_prepare_revert() {
  local series_dir="$1"
  local source_transaction="$2"
  local source_commit="$3"
  local transaction="$4"
  local audit="${series_dir}/.forge/promotions/${source_transaction}.jsonl"
  local parent="${source_commit}^"
  local line path prior new staged latest_state

  mkdir -p "${transaction}/new" "${transaction}/new-absent" \
    "${transaction}/backup" "${transaction}/absent" || return 1
  : > "${transaction}/work.tsv" || return 1
  : > "${transaction}/verified.tsv" || return 1
  : > "${transaction}/applied.paths" || return 1
  if [[ -f "${series_dir}/.forge/lifecycle.jsonl" ]]; then
    cp "${series_dir}/.forge/lifecycle.jsonl" "${transaction}/lifecycle.before" || return 1
  else
    : > "${transaction}/lifecycle.absent" || return 1
  fi

  while IFS= read -r line; do
    path="$(nf_ledger_json_value "$line" path)" || return 1
    prior="$(nf_ledger_json_value "$line" prior_state)"
    new="$(nf_ledger_json_value "$line" new_state)"
    nf_promotion_target_allowed "$series_dir" "$path" ||
      nf_promotion_fail "revert_invalid_path" "promotion ${source_transaction} recorded unsafe path ${path}" || return 1
    nf_ledger_latest_for_path "$series_dir" "$path" ||
      nf_promotion_fail "revert_ledger_missing" "no lifecycle state exists for ${path}" || return 1
    latest_state="$NF_LEDGER_LATEST_STATE"

    if [[ -e "${series_dir}/${path}" ]]; then
      mkdir -p "${transaction}/backup/$(dirname "$path")" || return 1
      cp "${series_dir}/${path}" "${transaction}/backup/${path}" || return 1
    else
      mkdir -p "${transaction}/absent/$(dirname "$path")" || return 1
      : > "${transaction}/absent/${path}" || return 1
    fi

    if git -C "$series_dir" cat-file -e "${parent}:${path}" 2>/dev/null; then
      staged="${transaction}/new/${path}"
      mkdir -p "$(dirname "$staged")" || return 1
      git -C "$series_dir" show "${parent}:${path}" > "$staged" || return 1
      printf '%s\t%s\n' "$path" "$(nf_sha256 "$staged")" >> "${transaction}/verified.tsv" || return 1
    else
      mkdir -p "${transaction}/new-absent/$(dirname "$path")" || return 1
      : > "${transaction}/new-absent/${path}" || return 1
      printf '%s\tabsent\n' "$path" >> "${transaction}/verified.tsv" || return 1
    fi
    printf '%s|%s|%s||\n' "$path" "$latest_state" "$prior" >> "${transaction}/work.tsv" || return 1
  done < "$audit"
}

nf_promotion_append_revert_ledger() {
  local series_dir="$1"
  local source_transaction="$2"
  local transaction="$3"
  local path prior new finding supersedes hash

  while IFS='|' read -r path prior new finding supersedes; do
    hash="absent"
    [[ ! -f "${series_dir}/${path}" ]] || hash="$(nf_sha256 "${series_dir}/${path}")" || return 1
    NF_LEDGER_DOCUMENT_PATH="$path"
    NF_LEDGER_CONTENT_HASH="$hash"
    NF_LEDGER_PRIOR_STATE="$prior"
    NF_LEDGER_NEW_STATE="$new"
    NF_LEDGER_ACTOR="revert"
    NF_LEDGER_CONFIRMATION_REF=""
    NF_LEDGER_TRANSACTION_ID="$(basename "$transaction")"
    NF_LEDGER_SOURCE_ARTEFACT="revert:${source_transaction}"
    NF_LEDGER_SUPERSEDED_BY=""
    nf_ledger_append "$series_dir" || return 1
  done < "${transaction}/work.tsv"
}

nf_promotion_commit_revert() {
  local series_dir="$1"
  local source_transaction="$2"
  local transaction="$3"
  local path prior new finding supersedes git_dir index subject count=0
  local -a paths

  while IFS='|' read -r path prior new finding supersedes; do
    paths[count]="$path"
    count=$((count + 1))
  done < "${transaction}/work.tsv"
  paths[count]=".forge/lifecycle.jsonl"
  count=$((count + 1))
  paths[count]=".forge/lifecycle.seal"

  git_dir="$(git -C "$series_dir" rev-parse --absolute-git-dir)" ||
    nf_promotion_fail "commit_failed" "could not locate the repository index" || return 1
  index="${git_dir}/index"
  if [[ -e "$index" ]]; then
    cp "$index" "${transaction}/index.before" ||
      nf_promotion_fail "commit_failed" "could not preserve the repository index" || return 1
  else
    : > "${transaction}/index.absent" || return 1
  fi

  subject="Revert promotion ${source_transaction} as $(basename "$transaction")"
  printf '%s\n' "$subject" > "${transaction}/commit.subject" ||
    nf_promotion_fail "commit_failed" "could not journal the revert commit subject" || return 1
  if ! git -C "$series_dir" add -A -- "${paths[@]}"; then
    nf_promotion_fail "commit_failed" "could not stage revert $(basename "$transaction")"
    return 1
  fi
  if ! git -C "$series_dir" -c commit.gpgsign=false commit --only -m "$subject" -- "${paths[@]}"; then
    nf_promotion_fail "commit_failed" "could not commit revert $(basename "$transaction")"
    return 1
  fi
  rm -f "${transaction}/index.before" "${transaction}/index.absent"
  NF_PROMOTION_COMMIT="$(git -C "$series_dir" rev-parse HEAD)"
}

nf_promotion_revert() {
  local series_dir="$1"
  local transaction="$2"
  local audit="${series_dir}/.forge/promotions/${transaction}.jsonl"
  local commit revert_id transaction completed failed_reason failed_detail

  NF_PROMOTION_FAIL_REASON=""
  NF_PROMOTION_FAIL_DETAIL=""
  NF_PROMOTION_TRANSACTION_ID=""
  NF_PROMOTION_COMMIT=""
  nf_promotion_acquire_lock "$series_dir" || return 1
  nf_promotion_recover "$series_dir" || {
    nf_promotion_release_lock "$series_dir"
    return 1
  }
  [[ -r "$audit" ]] || {
    nf_promotion_fail "history_not_found" "promotion ${transaction} is unknown"
    nf_promotion_release_lock "$series_dir"
    return 1
  }
  commit="$(git -C "$series_dir" log --format='%H' \
    --grep="^Promote transaction ${transaction} from artefact " -n 1)"
  [[ -n "$commit" ]] || {
    nf_promotion_fail "history_not_found" "promotion commit ${transaction} is missing"
    nf_promotion_release_lock "$series_dir"
    return 1
  }
  nf_promotion_revert_conflict "$series_dir" "$transaction" "$commit" || {
    nf_promotion_release_lock "$series_dir"
    return 1
  }
  revert_id="$(nf_new_job_id)"
  NF_PROMOTION_TRANSACTION_ID="$revert_id"
  transaction="${series_dir}/.forge/transactions/${revert_id}"
  mkdir -p "$transaction" || {
    nf_promotion_release_lock "$series_dir"
    return 1
  }

  if ! nf_promotion_prepare_revert "$series_dir" "$2" "$commit" "$transaction" ||
     ! nf_promotion_install_transaction "$series_dir" "$transaction" ||
     ! nf_promotion_append_revert_ledger "$series_dir" "$2" "$transaction" ||
     ! nf_promotion_commit_revert "$series_dir" "$2" "$transaction"; then
    [[ -n "$NF_PROMOTION_FAIL_REASON" ]] || nf_promotion_fail "revert_failed" "revert ${revert_id} failed"
    failed_reason="$NF_PROMOTION_FAIL_REASON"
    failed_detail="$NF_PROMOTION_FAIL_DETAIL"
    if ! nf_promotion_restore_transaction "$series_dir" "$transaction"; then
      nf_promotion_describe_repository_state "$series_dir" "$transaction"
      NF_PROMOTION_FAIL_REASON="rollback_failed"
      NF_PROMOTION_FAIL_DETAIL="revert failed (${failed_reason}: ${failed_detail}); rollback also failed; repository has a ${NF_PROMOTION_REPOSITORY_STATE}; transaction remains at ${transaction}; do not edit affected paths and rerun the command after correcting the filesystem error"
      nf_promotion_release_lock "$series_dir"
      return 1
    fi
    NF_PROMOTION_FAIL_REASON="$failed_reason"
    NF_PROMOTION_FAIL_DETAIL="$failed_detail"
    nf_promotion_release_lock "$series_dir"
    return 1
  fi

  printf '%s\n' "complete" > "${transaction}/phase" || {
    nf_promotion_fail "completion_failed" "revert committed, but its completion marker could not be written; rerun the command to recover ${transaction}"
    nf_promotion_release_lock "$series_dir"
    return 1
  }
  completed="${series_dir}/.forge/completed"
  mkdir -p "$completed" || {
    nf_promotion_fail "completion_failed" "revert committed, but completed transaction storage could not be created; rerun the command to recover ${transaction}"
    nf_promotion_release_lock "$series_dir"
    return 1
  }
  mv "$transaction" "${completed}/${revert_id}" || {
    nf_promotion_fail "completion_failed" "revert committed, but its transaction record remains at ${transaction}; rerun the command to recover it"
    nf_promotion_release_lock "$series_dir"
    return 1
  }
  nf_promotion_release_lock "$series_dir"
  NF_PROMOTION_TRANSACTION_ID="$revert_id"
}
