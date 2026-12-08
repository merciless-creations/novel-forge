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

# ─── 4.4: advisory summary (never gates startup) ────────────────────────────
#
# Task Group 9 (lib/ledger.sh's nf_ledger_reconcile() content-hash extension
# and its per-series sweep) is a separate wave from this one and is not
# implemented here. This prints the one thing Task 4.4 requires regardless
# of whether that sweep exists yet: the plain, previously-withdrawn claim
# corrected. Nothing below affects this script's exit status.
nf_health_probe_advisory_summary() {
  log_info "Reconciliation summary: not yet wired into this probe (enforce-canon-os-boundary Task Group 9)."
  log_info "OS-level write denials are not observed or logged: the operating system hands this process no record of a write it refused, so nothing in this summary claims to have seen or counted one."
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
