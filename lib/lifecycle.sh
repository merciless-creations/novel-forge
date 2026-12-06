#!/usr/bin/env bash
# lifecycle.sh — document lifecycle vocabulary for novel-forge
# Sourced by framework operations and by tests. Do not execute directly.
#
# Results are returned through the documented globals below so diagnostic
# output can never be mistaken for a return value.

# shellcheck disable=SC2034

# Closed lifecycle vocabulary. Components must consume this constant rather
# than defining their own state lists.
NF_DOCUMENT_STATES="imported proposed accepted superseded"
NF_LEGAL_TRANSITIONS="imported:proposed imported:accepted proposed:accepted proposed:imported accepted:superseded"

NF_LIFECYCLE_REASON=""
NF_TRANSITION_REQUIRES_CONFIRMATION=0
NF_AUTHORITY_RESULT=""
NF_AUTHORITY_REASON=""

nf_canon_region_paths() {
  local series_dir="$1"
  local directory relative

  [[ -d "$series_dir" ]] || return 1
  [[ -d "${series_dir}/canon" ]] && printf '%s\n' "canon/"
  [[ -d "${series_dir}/lore" ]] && printf '%s\n' "lore/"
  while IFS= read -r -d '' directory; do
    relative="${directory#"${series_dir}/"}"
    printf '%s/\n' "${relative%/}"
  done < <(find "$series_dir" -type d \( -name manuscript -o -name outline \) -print0)
}

nf_lifecycle_state_known() {
  local candidate="$1"
  local state

  for state in $NF_DOCUMENT_STATES; do
    [[ "$state" == "$candidate" ]] && return 0
  done
  return 1
}

nf_lifecycle_effective_state() {
  local candidate="$1"

  if nf_lifecycle_state_known "$candidate"; then
    printf '%s\n' "$candidate"
  else
    printf '%s\n' "imported"
  fi
}

# Pure transition predicate. A successful return allows the transition;
# failure denies it. NF_LIFECYCLE_REASON always explains the decision and
# NF_TRANSITION_REQUIRES_CONFIRMATION identifies transitions into accepted.
nf_lifecycle_transition_allowed() {
  local source="$1"
  local target="$2"
  local transition

  NF_LIFECYCLE_REASON=""
  NF_TRANSITION_REQUIRES_CONFIRMATION=0

  if ! nf_lifecycle_state_known "$source"; then
    NF_LIFECYCLE_REASON="unknown source state '${source}'; treated as imported for authority but invalid for transition"
    return 1
  fi
  if ! nf_lifecycle_state_known "$target"; then
    NF_LIFECYCLE_REASON="unknown target state '${target}'"
    return 1
  fi

  transition="${source}:${target}"
  case " $NF_LEGAL_TRANSITIONS " in
    *" ${transition} "*)
      [[ "$target" == "accepted" ]] && NF_TRANSITION_REQUIRES_CONFIRMATION=1
      NF_LIFECYCLE_REASON="allowed transition ${source} -> ${target}"
      return 0
      ;;
    *)
      NF_LIFECYCLE_REASON="illegal transition ${source} -> ${target}"
      return 1
      ;;
  esac
}

# Agents may propose lifecycle changes but cannot directly claim author
# acceptance. The promotion operation is the supported acceptance path.
nf_agent_may_set_status() {
  local target="$1"

  if [[ "$target" == "accepted" ]]; then
    NF_LIFECYCLE_REASON="an agent cannot set status accepted; use the promotion operation with author confirmation"
    return 1
  fi

  NF_LIFECYCLE_REASON="agent may set status ${target}"
  return 0
}

nf_lifecycle_status_rank() {
  case "$(nf_lifecycle_effective_state "$1")" in
    accepted)   printf '%s\n' "2" ;;
    proposed)   printf '%s\n' "1" ;;
    imported)   printf '%s\n' "0" ;;
    superseded) printf '%s\n' "-1" ;;
  esac
}

nf_lifecycle_kind_rank() {
  case "$1" in
    manuscript) printf '%s\n' "4" ;;
    outline)    printf '%s\n' "3" ;;
    lore)       printf '%s\n' "2" ;;
    canon)      printf '%s\n' "1" ;;
    *)          printf '%s\n' "0" ;;
  esac
}

# Compare two documents by status first and kind second. NF_AUTHORITY_RESULT is
# "first", "second", or "equal". Superseded documents always lose to current
# documents and are never consulted as sources of truth.
nf_lifecycle_compare_authority() {
  local first_status="$1"
  local first_kind="$2"
  local second_status="$3"
  local second_kind="$4"
  local first_effective second_effective first_rank second_rank

  NF_AUTHORITY_RESULT=""
  NF_AUTHORITY_REASON=""
  first_effective="$(nf_lifecycle_effective_state "$first_status")"
  second_effective="$(nf_lifecycle_effective_state "$second_status")"

  if [[ "$first_effective" == "superseded" || "$second_effective" == "superseded" ]]; then
    if [[ "$first_effective" == "$second_effective" ]]; then
      NF_AUTHORITY_RESULT="equal"
      NF_AUTHORITY_REASON="neither superseded document is consulted"
    elif [[ "$first_effective" == "superseded" ]]; then
      NF_AUTHORITY_RESULT="second"
      NF_AUTHORITY_REASON="first document is superseded and is not consulted"
    else
      NF_AUTHORITY_RESULT="first"
      NF_AUTHORITY_REASON="second document is superseded and is not consulted"
    fi
    return 0
  fi

  first_rank="$(nf_lifecycle_status_rank "$first_effective")"
  second_rank="$(nf_lifecycle_status_rank "$second_effective")"
  if [[ $first_rank -gt $second_rank ]]; then
    NF_AUTHORITY_RESULT="first"
    NF_AUTHORITY_REASON="first document has the higher status tier"
    return 0
  fi
  if [[ $second_rank -gt $first_rank ]]; then
    NF_AUTHORITY_RESULT="second"
    NF_AUTHORITY_REASON="second document has the higher status tier"
    return 0
  fi

  first_rank="$(nf_lifecycle_kind_rank "$first_kind")"
  second_rank="$(nf_lifecycle_kind_rank "$second_kind")"
  if [[ $first_rank -gt $second_rank ]]; then
    NF_AUTHORITY_RESULT="first"
    NF_AUTHORITY_REASON="status tiers match; first document kind has precedence"
  elif [[ $second_rank -gt $first_rank ]]; then
    NF_AUTHORITY_RESULT="second"
    NF_AUTHORITY_REASON="status tiers match; second document kind has precedence"
  else
    NF_AUTHORITY_RESULT="equal"
    NF_AUTHORITY_REASON="documents have equal status and kind precedence"
  fi
  return 0
}
