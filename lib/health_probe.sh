#!/usr/bin/env bash
# health_probe.sh — the managed OpenCode service's startup health probe, and
# the read side `novel-forge status` draws on.
#
# Unlike most of lib/*.sh, this file is not a sourced library: like
# lib/watcher.sh, it is an executable entry point (set -euo pipefail, a
# guarded main()) deployed alongside lib/platform.sh into
# <novels>/.novel-forge/health_probe.sh by setup.sh's install_watcher(), and
# invoked two different ways by two different identities:
#
#   bash health_probe.sh check   — run by the systemd ExecStartPre line / the
#                                   launchd ProgramArguments wrapper, AS THE
#                                   AGENT UID, immediately before the managed
#                                   OpenCode process starts.
#                                   canon-write-prevention's "Service Startup
#                                   Fails Closed On A Writable Protected
#                                   Path" requirement: verify-only, fail
#                                   closed, name the offending path.
#
#                                   This SHALL NOT create, modify, or reapply
#                                   any ACL entry (Task 4.5): it only ever
#                                   asks the kernel a direct permission
#                                   question, because it runs as the very
#                                   account an ACL grant names, and altering
#                                   an ACL entry that names you requires
#                                   being that path's owner or root — neither
#                                   of which this identity is. This is not an
#                                   assertion; it is the exact structural
#                                   fact tests/test_acl_grants.bats's "the
#                                   grantee account cannot alter the ACL
#                                   entry that grants it; only the owner can"
#                                   proves for real, under a real UID. All
#                                   ACL reapplication for non-retroactive
#                                   inheritance belongs to the author-owned
#                                   watcher normaliser (lib/watcher.sh,
#                                   Tasks 2.20-2.22), never to this file.
#
#   bash health_probe.sh status  — run by bin/novel-forge's `status`
#                                   subcommand, AS THE AUTHOR, to read the
#                                   heartbeat and a recent log tail without
#                                   administrator privilege
#                                   (service-account-isolation's
#                                   "Checking Service Health And Logs Does
#                                   Not Require Administrator Privilege").
#
# Exit status for `check`: 0 once the boundary verifies and the heartbeat is
# written; 1 if a protected or off-repository path is writable beyond what
# is enumerated, or if the heartbeat itself could not be written (a probe
# that cannot even report its own result is not one this service should
# trust either). Exit status for `status`: 0 when a heartbeat is on record;
# 1 when none is (the service has apparently never completed a successful
# startup check).
#
# The heartbeat file and log output live under NF_HEALTH_STATUS_DIR, a
# plain Unix-permission area owned <service-account>:<novel-forge-status
# group>, never an ACL grant: the agent creates both files itself, directly,
# every time, so there is no moved-in-content / non-retroactive-inheritance
# gap here for an ACL to close the way there is under a protected tree —
# ordinary group permission bits already say everything this needs. Setup.sh
# provisions that directory (mode 2750, setgid so new content inherits the
# status group regardless of the creating process's own primary group); this
# file only ever writes inside it, never creates or re-owns it.
#
# Failure reason codes recorded in NF_HEALTH_FAIL_REASON:
#   protected_path_writable     a path under the novels repository, outside
#                                the enumerated write exceptions, is writable
#   off_repository_writable     the OpenCode binary or (macOS) the
#                                secret-store env file is writable
#   heartbeat_write_failed      the boundary verified but the heartbeat
#                                could not be written or made group-readable
#   status_dir_missing          NF_HEALTH_STATUS_DIR does not exist; setup.sh
#                                should have created it before this ever runs

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/platform.sh
source "${SCRIPT_DIR}/platform.sh"
# shellcheck source=lib/lifecycle.sh
source "${SCRIPT_DIR}/lifecycle.sh"
# shellcheck source=lib/ledger.sh
source "${SCRIPT_DIR}/ledger.sh"

nf_resolve_paths

# ─── Configuration ──────────────────────────────────────────────────────────

NF_HEALTH_STATUS_DIR="${NF_HEALTH_STATUS_DIR:-/var/log/novel-forge-agent}"
NF_HEALTH_HEARTBEAT_FILE="${NF_HEALTH_HEARTBEAT_FILE:-${NF_HEALTH_STATUS_DIR}/heartbeat}"
NF_HEALTH_LOG_FILE="${NF_HEALTH_LOG_FILE:-${NF_HEALTH_STATUS_DIR}/opencode.log}"
NF_HEALTH_LOG_TAIL_LINES="${NF_HEALTH_LOG_TAIL_LINES:-20}"

NF_HEALTH_FAIL_REASON=""
NF_HEALTH_FAIL_DETAIL=""

# ─── 4.1/4.2: the scan ───────────────────────────────────────────────────────
#
# Mirrors nf_acl_verify_no_unexpected_write's enumerated exceptions exactly
# (lib/platform.sh) but cannot call that function: that one asks the
# question by shelling out through `sudo -n -u <account>` from the author's
# own install-time identity, and the service account this probe runs as has
# no sudo rights at all — by design, it is the hidden, non-interactive
# account service-account-isolation's own requirement describes. A probe
# that tried to sudo to itself would simply fail every time. Running
# natively as the UID in question, a plain `-w` test already asks the
# kernel the identical real question — the same access(2)/faccessat(2) path
# a real write attempt would take, ACL-aware on both platforms — with no
# privilege needed at all.

nf_health_probe_novels_dir_writable_beyond_enumerated() {
  local novels_dir="$1"
  local entry rel found=0

  [[ -d "$novels_dir" ]] || return 0

  while IFS= read -r -d '' entry; do
    [[ -L "$entry" ]] && continue
    rel="${entry#"${novels_dir}"/}"
    case "$rel" in
      .forge/staging | .forge/staging/* | */.forge/staging | */.forge/staging/*) continue ;;
      .forge/received | .forge/received/* | */.forge/received | */.forge/received/*) continue ;;
      .inbox/ready/*/processed.json) continue ;;
    esac
    if [[ -w "$entry" ]]; then
      NF_HEALTH_FAIL_DETAIL="${NF_HEALTH_FAIL_DETAIL}${entry}"$'\n'
      found=1
    fi
  done < <(find "$novels_dir" -print0)

  [[ $found -eq 0 ]]
}

# Task 4.2: the off-repository grants named in service-account-isolation's
# access-matrix requirement. OpenCode's own XDG application directories are
# deliberately NOT checked here: read-and-write there is the one named
# exception in that requirement, not a violation to flag.
nf_health_probe_off_repository_writable() {
  local opencode_bin="$1"
  local macos_env_file="$2"
  local found=0

  if [[ -n "$opencode_bin" && -e "$opencode_bin" && -w "$opencode_bin" ]]; then
    NF_HEALTH_FAIL_DETAIL="${NF_HEALTH_FAIL_DETAIL}${opencode_bin}"$'\n'
    found=1
  fi
  if [[ "$NF_OS" == "macos" && -n "$macos_env_file" && -e "$macos_env_file" && -w "$macos_env_file" ]]; then
    NF_HEALTH_FAIL_DETAIL="${NF_HEALTH_FAIL_DETAIL}${macos_env_file}"$'\n'
    found=1
  fi

  [[ $found -eq 0 ]]
}

# Task 4.1-4.3 combined: fails closed and names every offending path in
# NF_HEALTH_FAIL_DETAIL. Never attempts to fix anything it finds (Task 4.5).
nf_health_probe_check() {
  local novels_dir="$1"
  local opencode_bin="$2"
  local macos_env_file="$3"

  NF_HEALTH_FAIL_REASON=""
  NF_HEALTH_FAIL_DETAIL=""

  if ! nf_health_probe_novels_dir_writable_beyond_enumerated "$novels_dir"; then
    NF_HEALTH_FAIL_REASON="protected_path_writable"
    return 1
  fi
  if ! nf_health_probe_off_repository_writable "$opencode_bin" "$macos_env_file"; then
    NF_HEALTH_FAIL_REASON="off_repository_writable"
    return 1
  fi
}

# ─── 3.5: heartbeat ──────────────────────────────────────────────────────────

# Write-new-then-rename, the same atomic shape as lib/version.sh's install
# marker and lib/ledger.sh's seal: a reader of `status` must never observe a
# partially written heartbeat as a complete one. The permission is forced
# explicitly rather than left to the unit's own UMask= setting: a heartbeat
# the status group cannot read is indistinguishable, from the author's side,
# from a service that never started at all, which would defeat this file's
# entire purpose.
nf_health_probe_write_heartbeat() {
  local tmp

  if [[ ! -d "$NF_HEALTH_STATUS_DIR" ]]; then
    NF_HEALTH_FAIL_REASON="status_dir_missing"
    NF_HEALTH_FAIL_DETAIL="${NF_HEALTH_STATUS_DIR} does not exist; setup.sh should have created it before the service ever starts"
    return 1
  fi

  tmp="${NF_HEALTH_HEARTBEAT_FILE}.tmp.$$"
  if ! printf 'ok %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" > "$tmp"; then
    NF_HEALTH_FAIL_REASON="heartbeat_write_failed"
    NF_HEALTH_FAIL_DETAIL="could not write ${tmp}"
    return 1
  fi
  if ! chmod 640 "$tmp"; then
    NF_HEALTH_FAIL_REASON="heartbeat_write_failed"
    NF_HEALTH_FAIL_DETAIL="could not make ${tmp} group-readable"
    rm -f "$tmp"
    return 1
  fi
  if ! mv -f "$tmp" "$NF_HEALTH_HEARTBEAT_FILE"; then
    NF_HEALTH_FAIL_REASON="heartbeat_write_failed"
    NF_HEALTH_FAIL_DETAIL="could not install ${NF_HEALTH_HEARTBEAT_FILE}"
    rm -f "$tmp"
    return 1
  fi
}

# ─── 4.4/9.2: advisory summary (never gates startup) ────────────────────────

nf_health_probe_document_status() {
  local path="$1"

  awk '
    NR == 1 && $0 == "---" { front = 1; next }
    front && $0 == "---" { front = 0; next }
    front && /^status:[[:space:]]*/ {
      value = $0
      sub(/^status:[[:space:]]*/, "", value)
      gsub(/^['\''"]|['\''"]$/, "", value)
      print value
      found = 1
    }
    END { if (!found) exit 1 }
  ' "$path"
}

nf_health_probe_reconcile_series() {
  local series_dir="$1"
  local ledger="${series_dir}/.forge/lifecycle.jsonl"
  local line outcome path front_matter_state duplicate i
  local count=0
  local -a paths

  [[ -r "$ledger" ]] || return 0
  if ! nf_ledger_verify_integrity "$series_dir"; then
    log_warn "Reconciliation: $(basename "$series_dir"): lifecycle record unreadable (${NF_LEDGER_FAIL_REASON}): ${NF_LEDGER_FAIL_DETAIL}"
    NF_HEALTH_RECONCILE_DISAGREEMENTS=$((NF_HEALTH_RECONCILE_DISAGREEMENTS + 1))
    return 0
  fi

  while IFS= read -r line; do
    if ! outcome="$(nf_ledger_json_value "$line" outcome 2>/dev/null)"; then
      outcome=""
    fi
    [[ "$outcome" != "rejected" ]] || continue
    path="$(nf_ledger_json_value "$line" path)" || continue
    duplicate=0
    for ((i = 0; i < count; i++)); do
      if [[ "${paths[i]}" == "$path" ]]; then
        duplicate=1
        break
      fi
    done
    if [[ $duplicate -eq 0 ]]; then
      paths[count]="$path"
      count=$((count + 1))
    fi
  done < "$ledger"

  for ((i = 0; i < count; i++)); do
    path="${paths[i]}"
    NF_HEALTH_RECONCILE_TRACKED=$((NF_HEALTH_RECONCILE_TRACKED + 1))
    if ! nf_ledger_latest_for_path "$series_dir" "$path"; then
      log_warn "Reconciliation: $(basename "$series_dir")/${path}: ${NF_LEDGER_FAIL_REASON:-ledger_unreadable}: ${NF_LEDGER_FAIL_DETAIL:-could not read its lifecycle record}"
      NF_HEALTH_RECONCILE_DISAGREEMENTS=$((NF_HEALTH_RECONCILE_DISAGREEMENTS + 1))
      continue
    fi

    front_matter_state="$NF_LEDGER_LATEST_STATE"
    if [[ -f "${series_dir}/${path}" ]]; then
      front_matter_state="$(nf_health_probe_document_status "${series_dir}/${path}" 2>/dev/null || printf '%s' 'missing')"
    fi

    if nf_ledger_reconcile "$series_dir" "$path" "$front_matter_state"; then
      NF_HEALTH_RECONCILE_AGREEMENTS=$((NF_HEALTH_RECONCILE_AGREEMENTS + 1))
    else
      log_warn "Reconciliation: $(basename "$series_dir")/${path}: ${NF_LEDGER_FAIL_REASON}: ${NF_LEDGER_FAIL_DETAIL} recorded_hash=${NF_LEDGER_RECORDED_HASH:-none} current_hash=${NF_LEDGER_CURRENT_HASH:-none}"
      NF_HEALTH_RECONCILE_DISAGREEMENTS=$((NF_HEALTH_RECONCILE_DISAGREEMENTS + 1))
    fi
  done
  return 0
}

nf_health_probe_advisory_summary() {
  local series_file series_dir

  NF_HEALTH_RECONCILE_TRACKED=0
  NF_HEALTH_RECONCILE_AGREEMENTS=0
  NF_HEALTH_RECONCILE_DISAGREEMENTS=0
  if [[ -d "$NF_NOVELS_DIR" ]]; then
    while IFS= read -r -d '' series_file; do
      series_dir="$(dirname "$series_file")"
      nf_health_probe_reconcile_series "$series_dir"
    done < <(find "$NF_NOVELS_DIR" -type f -name 'SERIES.yaml' -print0)
  fi

  log_info "Reconciliation summary: ${NF_HEALTH_RECONCILE_TRACKED} tracked document(s), ${NF_HEALTH_RECONCILE_AGREEMENTS} agreement(s), ${NF_HEALTH_RECONCILE_DISAGREEMENTS} disagreement(s). Findings are advisory and did not gate startup."
  log_info "OS-level write denials are not logged or summarised; the filesystem gives Novel Forge no application-level record of a refused shell or interpreter write."
  log_info "A write rejected by promotion's own target validation is observable and is recorded as a rejected lifecycle entry."
  return 0
}

# ─── `novel-forge status`: the read side ────────────────────────────────────

nf_health_probe_report_status() {
  local heartbeat_line=""
  local ok=1

  if [[ -r "$NF_HEALTH_HEARTBEAT_FILE" ]]; then
    heartbeat_line="$(< "$NF_HEALTH_HEARTBEAT_FILE")" || heartbeat_line=""
  fi

  if [[ -z "$heartbeat_line" ]]; then
    printf 'Managed service heartbeat: no heartbeat recorded yet.\n'
    printf 'Either the managed OpenCode service has never completed a successful startup check, or your account is not (yet) a member of the %s group — log out and back in after setup adds you to it.\n' "${NF_SERVICE_STATUS_GROUP:-novel-forge-status}"
    ok=0
  else
    printf 'Managed service heartbeat: %s\n' "$heartbeat_line"
  fi

  printf '\nRecent log output (%s):\n' "$NF_HEALTH_LOG_FILE"
  if [[ -r "$NF_HEALTH_LOG_FILE" ]]; then
    tail -n "$NF_HEALTH_LOG_TAIL_LINES" "$NF_HEALTH_LOG_FILE"
  else
    printf '(no log output readable yet)\n'
  fi

  [[ $ok -eq 1 ]]
}

# ─── Main ───────────────────────────────────────────────────────────────────

main() {
  local mode="${1:-}"
  local opencode_bin="${NF_OPENCODE:-}"
  local macos_env_file=""

  [[ "$NF_OS" == "macos" ]] && macos_env_file="${HOME}/.config/novel-forge/env"

  case "$mode" in
    check)
      if nf_health_probe_check "$NF_NOVELS_DIR" "$opencode_bin" "$macos_env_file"; then
        if nf_health_probe_write_heartbeat; then
          log_ok "Startup health probe verified the OS boundary; heartbeat written."
          nf_health_probe_advisory_summary
          exit 0
        fi
        log_error "Startup health probe verified the OS boundary but could not record it (${NF_HEALTH_FAIL_REASON}): ${NF_HEALTH_FAIL_DETAIL}"
        exit 1
      fi
      log_error "Startup health probe refusing to start the managed service (${NF_HEALTH_FAIL_REASON}). Writable beyond what is enumerated:"
      log_error "${NF_HEALTH_FAIL_DETAIL}"
      exit 1
      ;;
    status)
      if nf_health_probe_report_status; then
        exit 0
      fi
      exit 1
      ;;
    *)
      log_error "Usage: health_probe.sh {check|status}"
      exit 2
      ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi
