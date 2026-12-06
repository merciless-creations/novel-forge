#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  # shellcheck source=lib/lifecycle.sh
  source "${NF_REPO_ROOT}/lib/lifecycle.sh"
}

teardown() {
  nf_sandbox_teardown
}

@test "every specified legal lifecycle transition is allowed" {
  local transition source target

  for transition in $NF_LEGAL_TRANSITIONS; do
    source="${transition%%:*}"
    target="${transition##*:}"

    nf_lifecycle_transition_allowed "$source" "$target"
    [[ "$NF_LIFECYCLE_REASON" == *"${source} -> ${target}"* ]]
  done
}

@test "every unspecified lifecycle transition is denied with both states in the reason" {
  local source target transition

  for source in $NF_DOCUMENT_STATES; do
    for target in $NF_DOCUMENT_STATES; do
      transition="${source}:${target}"
      case " $NF_LEGAL_TRANSITIONS " in
        *" ${transition} "*) continue ;;
      esac

      if nf_lifecycle_transition_allowed "$source" "$target"; then
        false
      fi
      [[ "$NF_LIFECYCLE_REASON" == *"${source} -> ${target}"* ]]
    done
  done
}

@test "transitions into accepted declare the author-confirmation requirement" {
  nf_lifecycle_transition_allowed "proposed" "accepted"

  [ "$NF_TRANSITION_REQUIRES_CONFIRMATION" -eq 1 ]
}

@test "an agent cannot self-accept a document" {
  if nf_agent_may_set_status "accepted"; then
    false
  fi

  [[ "$NF_LIFECYCLE_REASON" == *"promotion operation"* ]]
}

@test "accepted canon outranks an imported manuscript across status tiers" {
  nf_lifecycle_compare_authority "imported" "manuscript" "accepted" "canon"

  [ "$NF_AUTHORITY_RESULT" = "second" ]
}

@test "manuscript outranks canon within the accepted tier" {
  nf_lifecycle_compare_authority "accepted" "manuscript" "accepted" "canon"

  [ "$NF_AUTHORITY_RESULT" = "first" ]
}

@test "superseded content is never consulted against current content" {
  nf_lifecycle_compare_authority "superseded" "manuscript" "imported" "canon"

  [ "$NF_AUTHORITY_RESULT" = "second" ]
  [[ "$NF_AUTHORITY_REASON" == *"not consulted"* ]]
}

@test "an unknown status is treated as imported for authority" {
  nf_lifecycle_compare_authority "final" "manuscript" "proposed" "canon"

  [ "$NF_AUTHORITY_RESULT" = "second" ]
}
