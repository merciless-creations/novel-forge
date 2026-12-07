#!/usr/bin/env bash
# findings.sh — staged editorial finding records for novel-forge
# Sourced by framework operations and by tests. Do not execute directly.
#
# Requires: lib/platform.sh sourced first for nf_sha256.
#
# Callers populate the finding fields below, then call nf_write_finding with
# the series staging directory. Results are returned through NF_FINDING_ID and
# NF_FINDING_PATH rather than stdout.
#
# Failure reason codes:
#   invalid_severity       severity is not blocker, warning, or note
#   missing_target         target path is empty
#   missing_rule           rule identifier is empty
#   missing_location       line or range reference is empty
#   missing_observed_text  observed text is empty
#   missing_canon_source   justifying canon source is empty
#   finding_not_found      resolution names no staged finding
#   invalid_utf8_field     a JSON field is not valid UTF-8

# shellcheck disable=SC2034

NF_FINDING_SEVERITIES="blocker warning note"

NF_FINDING_ID=""
NF_FINDING_PATH=""
NF_FINDING_FAIL_REASON=""
NF_FINDING_RULE_ID=""
NF_FINDING_SEVERITY=""
NF_FINDING_TARGET_PATH=""
NF_FINDING_LOCATION=""
NF_FINDING_OBSERVED_TEXT=""
NF_FINDING_PROPOSED_REPLACEMENT=""
NF_FINDING_CANON_SOURCE=""

nf_finding_severity_known() {
  local candidate="$1"
  local severity

  for severity in $NF_FINDING_SEVERITIES; do
    [[ "$severity" == "$candidate" ]] && return 0
  done
  return 1
}

nf_finding_normalize_match() {
  local matched_text="$1"

  LC_ALL=C printf '%s' "$matched_text" |
    tr '\r\n\t' '   ' |
    awk '{$1=$1; print}'
}

nf_finding_derive_id() {
  local target_path="$1"
  local rule_id="$2"
  local matched_text="$3"
  local normalized identity_file

  NF_FINDING_ID=""
  normalized="$(nf_finding_normalize_match "$matched_text")"
  identity_file="$(mktemp "${TMPDIR:-/tmp}/novel-forge-finding.XXXXXX")" || return 1
  printf '%s\n%s\n%s\n' "$target_path" "$rule_id" "$normalized" > "$identity_file"
  if ! NF_FINDING_ID="$(nf_sha256 "$identity_file")"; then
    rm -f "$identity_file"
    return 1
  fi
  rm -f "$identity_file"
  return 0
}

nf_findings_json_escape() {
  local s="$1"

  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

nf_finding_validate() {
  NF_FINDING_FAIL_REASON=""

  if ! nf_finding_severity_known "$NF_FINDING_SEVERITY"; then
    NF_FINDING_FAIL_REASON="invalid_severity"
  elif [[ -z "$NF_FINDING_TARGET_PATH" ]]; then
    NF_FINDING_FAIL_REASON="missing_target"
  elif [[ -z "$NF_FINDING_RULE_ID" ]]; then
    NF_FINDING_FAIL_REASON="missing_rule"
  elif [[ -z "$NF_FINDING_LOCATION" ]]; then
    NF_FINDING_FAIL_REASON="missing_location"
  elif [[ -z "$NF_FINDING_OBSERVED_TEXT" ]]; then
    NF_FINDING_FAIL_REASON="missing_observed_text"
  elif [[ -z "$NF_FINDING_CANON_SOURCE" ]]; then
    NF_FINDING_FAIL_REASON="missing_canon_source"
  elif ! nf_utf8_valid "$NF_FINDING_RULE_ID" ||
       ! nf_utf8_valid "$NF_FINDING_SEVERITY" ||
       ! nf_utf8_valid "$NF_FINDING_TARGET_PATH" ||
       ! nf_utf8_valid "$NF_FINDING_LOCATION" ||
       ! nf_utf8_valid "$NF_FINDING_OBSERVED_TEXT" ||
       ! nf_utf8_valid "$NF_FINDING_PROPOSED_REPLACEMENT" ||
       ! nf_utf8_valid "$NF_FINDING_CANON_SOURCE"; then
    NF_FINDING_FAIL_REASON="invalid_utf8_field"
  else
    return 0
  fi
  return 1
}

nf_write_finding() {
  local staging_dir="$1"
  local findings_dir temporary

  NF_FINDING_ID=""
  NF_FINDING_PATH=""
  nf_finding_validate || return 1
  nf_finding_derive_id "$NF_FINDING_TARGET_PATH" "$NF_FINDING_RULE_ID" "$NF_FINDING_OBSERVED_TEXT" || return 1

  findings_dir="${staging_dir}/findings"
  mkdir -p "$findings_dir" || return 1
  NF_FINDING_PATH="${findings_dir}/${NF_FINDING_ID}.json"
  temporary="${NF_FINDING_PATH}.tmp.$$"

  {
    printf '{\n'
    printf '  "schema": 1,\n'
    printf '  "identifier": "%s",\n' "$(nf_findings_json_escape "$NF_FINDING_ID")"
    printf '  "rule_identifier": "%s",\n' "$(nf_findings_json_escape "$NF_FINDING_RULE_ID")"
    printf '  "severity": "%s",\n' "$(nf_findings_json_escape "$NF_FINDING_SEVERITY")"
    printf '  "target_path": "%s",\n' "$(nf_findings_json_escape "$NF_FINDING_TARGET_PATH")"
    printf '  "location": "%s",\n' "$(nf_findings_json_escape "$NF_FINDING_LOCATION")"
    printf '  "observed_text": "%s",\n' "$(nf_findings_json_escape "$NF_FINDING_OBSERVED_TEXT")"
    if [[ -n "$NF_FINDING_PROPOSED_REPLACEMENT" ]]; then
      printf '  "proposed_replacement": "%s",\n' "$(nf_findings_json_escape "$NF_FINDING_PROPOSED_REPLACEMENT")"
    fi
    printf '  "canon_source": "%s",\n' "$(nf_findings_json_escape "$NF_FINDING_CANON_SOURCE")"
    printf '  "status": "open"\n'
    printf '}\n'
  } > "$temporary" || return 1

  mv "$temporary" "$NF_FINDING_PATH"
}

nf_mark_finding_resolved() {
  local staging_dir="$1"
  local finding_id="$2"
  local resolution_reference="$3"
  local finding_path resolution_path temporary

  NF_FINDING_FAIL_REASON=""
  if ! nf_utf8_valid "$finding_id" || ! nf_utf8_valid "$resolution_reference"; then
    NF_FINDING_FAIL_REASON="invalid_utf8_field"
    return 1
  fi
  finding_path="${staging_dir}/findings/${finding_id}.json"
  if [[ ! -f "$finding_path" ]]; then
    NF_FINDING_FAIL_REASON="finding_not_found"
    return 1
  fi

  resolution_path="${staging_dir}/findings/${finding_id}.resolved.json"
  temporary="${resolution_path}.tmp.$$"
  {
    printf '{\n'
    printf '  "schema": 1,\n'
    printf '  "identifier": "%s",\n' "$(nf_findings_json_escape "$finding_id")"
    printf '  "status": "resolved",\n'
    printf '  "resolution_reference": "%s",\n' "$(nf_findings_json_escape "$resolution_reference")"
    printf '  "resolved_at": "%s"\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    printf '}\n'
  } > "$temporary" || return 1

  mv "$temporary" "$resolution_path"
  NF_FINDING_PATH="$resolution_path"
}
