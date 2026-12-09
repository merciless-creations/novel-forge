#!/usr/bin/env bash
# service_account.sh — the novel-forge-agent OS account, its groups, and its
# state directory.
# Sourced by setup.sh and by tests. Do not execute directly.
#
# Requires: lib/platform.sh and lib/version.sh sourced first (NF_OS, log_*,
# nf_new_job_id, marker_get/marker_set, NF_CONFIG_DIR).
#
# This file does NOT set -euo pipefail because it is sourced. Callers must
# set their own error handling.
#
# service-account-isolation requires a hidden, non-interactive service
# account dedicated to running the managed OpenCode service, on both Linux
# (useradd/groupadd) and macOS (dscl/dseditgroup), and requires that
# ownership of that account, its primary group, the novel-forge-status
# group, and its state directory be proven — never assumed from a matching
# name — before any of them is re-hardened or deleted. This library is that
# creation and ownership-proof mechanism. ACL grants, service-unit
# conversion, and the watcher's ACL normaliser are later waves and are not
# implemented here.
#
# The ownership proof follows the same two-part pattern lib/migrations.sh's
# nf_withdraw_owned_directory() already applies to the AI Writers Workshop
# checkout and the Mem0 binary: a durable record in the install-state marker
# store, cross-checked against an on-disk or in-object marker carrying the
# same token. For the service account, the token lives in the account's
# comment/GECOS field (Linux) or RealName field (macOS); for its state
# directory, the token lives in a `.novel-forge-owner` file inside it,
# exactly like the existing MCP-checkout mechanism. A group is trusted only
# when the account itself verifies AND the group's current GID matches the
# GID recorded at creation.
#
# Failure reason codes recorded in NF_SA_FAIL_REASON:
#   missing_privilege    neither already root nor a sudo binary is available
#   missing_tooling      the host lacks the account-management tooling this
#                        platform requires (named in NF_SA_FAIL_DETAIL)
#   name_conflict        an account or group with the expected name exists
#                        and does not verify as Novel-Forge-owned
#   uid_space_exhausted  (macOS) no unused UID below 500 is available
#   creation_failed      the underlying account/group-creation command failed
#   state_dir_failed     the state directory could not be created, marked,
#                        or re-verified
#   verification_failed  post-provisioning verification did not confirm the
#                        intended account shape
#   credential_stage_failed the account's own copy of the OpenCode provider
#                        credential could not be written, owned, or secured
#
# shellcheck disable=SC2034

# ─── Configuration (overridable by tests before sourcing) ──────────────────

NF_SERVICE_ACCOUNT_NAME="${NF_SERVICE_ACCOUNT_NAME:-novel-forge-agent}"
NF_SERVICE_ACCOUNT_GROUP="${NF_SERVICE_ACCOUNT_GROUP:-${NF_SERVICE_ACCOUNT_NAME}}"
NF_SERVICE_STATUS_GROUP="${NF_SERVICE_STATUS_GROUP:-novel-forge-status}"

if [[ "${NF_OS:-}" == "macos" ]]; then
  NF_SERVICE_ACCOUNT_HOME="${NF_SERVICE_ACCOUNT_HOME:-/var/${NF_SERVICE_ACCOUNT_NAME}}"
else
  NF_SERVICE_ACCOUNT_HOME="${NF_SERVICE_ACCOUNT_HOME:-/var/lib/${NF_SERVICE_ACCOUNT_NAME}}"
fi

# ─── Results ─────────────────────────────────────────────────────────────

NF_SA_FAIL_REASON=""
NF_SA_FAIL_DETAIL=""
# "absent" | "unowned" | "owned" — set by every verify_*_owned call.
NF_SA_OWNERSHIP_STATE=""
# "created" | "hardened" — set by nf_service_account_ensure() on success.
NF_SERVICE_ACCOUNT_RESULT=""
# "staged" | "absent" | "failed" — set by
# nf_service_account_stage_opencode_credential() on every call.
NF_SA_CREDENTIAL_STAGE_RESULT=""

# ─── Privilege and tooling ──────────────────────────────────────────────────

# Runs a command as root, directly if already root, through sudo otherwise.
# Does not decide whether privilege escalation is *available*; that is
# nf_sa_have_privilege()'s job, checked once up front so a missing-sudo host
# fails with one clear message instead of a storm of individual command
# failures.
nf_sa_priv() {
  if [[ "$(id -u)" -eq 0 ]]; then
    "$@"
  else
    sudo "$@"
  fi
}

nf_sa_have_privilege() {
  [[ "$(id -u)" -eq 0 ]] && return 0
  command -v sudo > /dev/null 2>&1
}

nf_sa_nologin_shell() {
  local candidate

  for candidate in /usr/sbin/nologin /sbin/nologin /bin/false /usr/bin/false; do
    [[ -x "$candidate" ]] && { printf '%s\n' "$candidate"; return 0; }
  done
  return 1
}

nf_sa_tooling_ok() {
  local tool

  if [[ "$NF_OS" == "linux" ]]; then
    for tool in useradd usermod groupadd id getent; do
      command -v "$tool" > /dev/null 2>&1 || {
        NF_SA_FAIL_DETAIL="required tool '${tool}' is not installed"
        return 1
      }
    done
    nf_sa_nologin_shell > /dev/null || {
      NF_SA_FAIL_DETAIL="no non-interactive shell (nologin or false) was found on this host"
      return 1
    }
  elif [[ "$NF_OS" == "macos" ]]; then
    for tool in dscl dseditgroup id; do
      command -v "$tool" > /dev/null 2>&1 || {
        NF_SA_FAIL_DETAIL="required tool '${tool}' is not installed"
        return 1
      }
    done
  else
    NF_SA_FAIL_DETAIL="unsupported platform '${NF_OS}'"
    return 1
  fi
}

# A generated per-install token: safe in a GECOS field (shadow-utils rejects
# ':' and ',' in a comment), safe in a macOS RealName field, and safe as a
# bare line in an owner-marker file. nf_new_job_id already produces exactly
# this shape (lowercase hex and hyphens) for job identifiers; reusing it here
# avoids inventing a second token format for the same "unguessable, generated
# once" requirement.
nf_sa_generate_token() {
  printf 'novel-forge-%s\n' "$(nf_new_job_id)"
}

# ─── Account and group inspection (read-only; never mutates) ───────────────

nf_sa_account_exists() {
  id -u "$1" > /dev/null 2>&1
}

nf_sa_account_uid() {
  id -u "$1" 2>/dev/null
}

nf_sa_group_exists() {
  local group="$1"

  if [[ "$NF_OS" == "linux" ]]; then
    getent group "$group" > /dev/null 2>&1
  else
    dscl . -read "/Groups/${group}" > /dev/null 2>&1
  fi
}

nf_sa_group_gid() {
  local group="$1"

  if [[ "$NF_OS" == "linux" ]]; then
    getent group "$group" | awk -F: '{print $3}'
  else
    dscl . -read "/Groups/${group}" PrimaryGroupID 2>/dev/null | awk '{print $2}'
  fi
}

# Reads a single-valued dscl attribute. dscl prints "Key: value" on one line
# when the value needs no escaping (true for our plain hex-and-hyphen
# tokens); the fallback branch handles the rarer multi-line form.
#
# A bare key name is not always echoed back bare: dscl resolves an
# unqualified key against the Standard attribute dictionary first (RealName,
# UserShell, Password, UniqueID, PrimaryGroupID and NFSHomeDirectory all
# live there, and come back as plain "Key: value"), but a key with no
# Standard entry — IsHidden is the one this file reads — is a Native
# attribute, and dscl echoes those with the type qualifier attached even
# though it was both written and requested using the bare name:
# "dsAttrTypeNative:IsHidden: 1", not "IsHidden: 1". Confirmed against real
# `dscl -read` transcripts (nixbld-style build users, and Apple Stack
# Exchange's own "dsAttrTypeNative:IsHidden: 1" / "No such key" diagnostic)
# rather than against a real macOS host here. Matching only the bare prefix
# made this read silently return empty for IsHidden specifically — the
# Standard attributes above were never affected, which is why only the
# IsHidden-dependent hidden-account check ever failed. Checking for the key
# preceded by either nothing or a "word:" qualifier is what makes the bare
# and qualified forms read alike.
nf_sa_dscl_read() {
  local path="$1"
  local key="$2"

  dscl . -read "$path" "$key" 2>/dev/null | awk -v key="${key}" '
    NR == 1 {
      bare = key ": "
      if (index($0, bare) == 1) {
        print substr($0, length(bare) + 1)
        found = 1
        next
      }
      qualified = ":" bare
      pos = index($0, qualified)
      if (pos > 0) {
        print substr($0, pos + length(qualified))
        found = 1
      }
      next
    }
    found { exit }
    { sub(/^ /, ""); print; exit }
  '
}

nf_sa_account_token() {
  local name="$1"

  if [[ "$NF_OS" == "linux" ]]; then
    getent passwd "$name" | awk -F: '{print $5}'
  else
    nf_sa_dscl_read "/Users/${name}" RealName
  fi
}

# ─── Ownership proof (Task 1.8, 1.9, 1.10) ──────────────────────────────────

# Verifies the service account itself: it exists, the install marker records
# its name/token/UID, and the account's own comment/RealName field and UID
# currently match that record. Sets NF_SA_OWNERSHIP_STATE to "absent" (no
# such account), "unowned" (exists but does not verify — NF_SA_FAIL_DETAIL
# names why), or "owned".
nf_sa_verify_account_owned() {
  local name="$1"
  local recorded_name recorded_token recorded_uid actual_token actual_uid

  NF_SA_FAIL_DETAIL=""

  if ! nf_sa_account_exists "$name"; then
    NF_SA_OWNERSHIP_STATE="absent"
    return 1
  fi

  recorded_name="$(marker_get owned_service_account_name)" || {
    NF_SA_OWNERSHIP_STATE="unowned"
    NF_SA_FAIL_DETAIL="the install marker does not record an owned service account"
    return 1
  }
  if [[ "$recorded_name" != "$name" ]]; then
    NF_SA_OWNERSHIP_STATE="unowned"
    NF_SA_FAIL_DETAIL="the install marker records a different account name (${recorded_name})"
    return 1
  fi
  recorded_token="$(marker_get owned_service_account_token)" || {
    NF_SA_OWNERSHIP_STATE="unowned"
    NF_SA_FAIL_DETAIL="the install marker has no ownership token for the service account"
    return 1
  }
  recorded_uid="$(marker_get owned_service_account_uid)" || {
    NF_SA_OWNERSHIP_STATE="unowned"
    NF_SA_FAIL_DETAIL="the install marker has no recorded UID for the service account"
    return 1
  }

  actual_uid="$(nf_sa_account_uid "$name")" || actual_uid=""
  if [[ "$actual_uid" != "$recorded_uid" ]]; then
    NF_SA_OWNERSHIP_STATE="unowned"
    NF_SA_FAIL_DETAIL="the account's current UID (${actual_uid}) does not match the install record (${recorded_uid})"
    return 1
  fi

  actual_token="$(nf_sa_account_token "$name")" || actual_token=""
  if [[ "$actual_token" != "$recorded_token" ]]; then
    NF_SA_OWNERSHIP_STATE="unowned"
    NF_SA_FAIL_DETAIL="the account's comment/RealName field does not carry the recorded ownership token"
    return 1
  fi

  NF_SA_OWNERSHIP_STATE="owned"
}

# Verifies a group (the primary group or the status group) is Novel-Forge-
# owned: the service account itself must verify, and the group's current
# GID must match the GID recorded under gid_marker_key at creation.
nf_sa_verify_group_owned() {
  local group="$1"
  local gid_marker_key="$2"
  local recorded_gid actual_gid

  nf_sa_verify_account_owned "$NF_SERVICE_ACCOUNT_NAME" || return 1

  if ! nf_sa_group_exists "$group"; then
    NF_SA_OWNERSHIP_STATE="absent"
    return 1
  fi

  recorded_gid="$(marker_get "$gid_marker_key")" || {
    NF_SA_OWNERSHIP_STATE="unowned"
    NF_SA_FAIL_DETAIL="the install marker has no recorded GID for ${group}"
    return 1
  }
  actual_gid="$(nf_sa_group_gid "$group")" || actual_gid=""
  if [[ "$actual_gid" != "$recorded_gid" ]]; then
    NF_SA_OWNERSHIP_STATE="unowned"
    NF_SA_FAIL_DETAIL="${group}'s current GID (${actual_gid}) does not match the install record (${recorded_gid})"
    return 1
  fi

  NF_SA_OWNERSHIP_STATE="owned"
}

# Verifies the state directory the same way: a recorded path and token in
# the marker store, cross-checked against the on-disk .novel-forge-owner
# file, read with privilege because the directory is mode 700 and owned by
# the service account, not by whichever account is running setup.
nf_sa_verify_state_dir_owned() {
  local dir="$1"
  local recorded_dir recorded_token actual_token

  recorded_dir="$(marker_get owned_service_account_state_dir)" || {
    NF_SA_FAIL_DETAIL="no install record names an owned state directory"
    return 1
  }
  if [[ "${recorded_dir%/}" != "${dir%/}" ]]; then
    NF_SA_FAIL_DETAIL="the install record names ${recorded_dir}, not ${dir}"
    return 1
  fi
  recorded_token="$(marker_get owned_service_account_state_token)" || {
    NF_SA_FAIL_DETAIL="the install record has no ownership token for the state directory"
    return 1
  }
  actual_token="$(nf_sa_priv cat "${dir}/.novel-forge-owner" 2> /dev/null)" || {
    NF_SA_FAIL_DETAIL="its on-disk ownership marker is absent or unreadable"
    return 1
  }
  if [[ "$actual_token" != "$recorded_token" ]]; then
    NF_SA_FAIL_DETAIL="its on-disk ownership token does not match the install record"
    return 1
  fi
}

# ─── Creation (Tasks 1.1, 1.2, 1.3, 1.7) ────────────────────────────────────

nf_sa_create_group() {
  local group="$1"

  if [[ "$NF_OS" == "linux" ]]; then
    nf_sa_priv groupadd --system "$group"
  else
    nf_sa_priv dseditgroup -o create "$group"
  fi
}

nf_sa_create_account_linux() {
  local name="$1" group="$2" home="$3" token="$4"
  local shell

  shell="$(nf_sa_nologin_shell)" || return 1
  nf_sa_create_group "$group" || return 1
  nf_sa_priv useradd --system --no-create-home \
    --home-dir "$home" --shell "$shell" --gid "$group" \
    --comment "$token" "$name"
}

# macOS UIDs below 500 are the interactive-user threshold the Login Window's
# Hide500Users convention keys off. Scans a conservative daemon-account band
# (200-499) rather than the full sub-500 range, leaving lower values to
# whatever already-established system accounts a given macOS release ships.
nf_sa_pick_macos_uid() {
  local taken uid

  taken="$(dscl . -list /Users UniqueID 2> /dev/null | awk '{print $2}')"
  for ((uid = 200; uid < 500; uid++)); do
    if ! grep -qxF "$uid" <<< "$taken"; then
      printf '%s\n' "$uid"
      return 0
    fi
  done
  return 1
}

# Not executable or verifiable from this Linux development machine; written
# to the exact shape design.md's decision section specifies (matching how
# Datadog's _dd-agent and comparable hidden daemon accounts are created) and
# must be confirmed on a real macOS host — see the implementation report.
nf_sa_create_account_macos() {
  local name="$1" group="$2" home="$3" token="$4"
  local group_gid uid g

  nf_sa_create_group "$group" || return 1
  group_gid="$(nf_sa_group_gid "$group")" || return 1
  uid="$(nf_sa_pick_macos_uid)" || {
    NF_SA_FAIL_REASON="uid_space_exhausted"
    return 1
  }

  nf_sa_priv dscl . -create "/Users/${name}" || return 1
  nf_sa_priv dscl . -create "/Users/${name}" UserShell /usr/bin/false || return 1
  nf_sa_priv dscl . -create "/Users/${name}" RealName "$token" || return 1
  nf_sa_priv dscl . -create "/Users/${name}" UniqueID "$uid" || return 1
  nf_sa_priv dscl . -create "/Users/${name}" PrimaryGroupID "$group_gid" || return 1
  nf_sa_priv dscl . -create "/Users/${name}" NFSHomeDirectory "$home" || return 1
  nf_sa_priv dscl . -create "/Users/${name}" Password '*' || return 1
  nf_sa_priv dscl . -create "/Users/${name}" IsHidden 1 || return 1

  for g in admin wheel staff; do
    nf_sa_priv dseditgroup -o edit -d "$name" -t user "$g" > /dev/null 2>&1 || true
  done

  # Every caller grants this account ACLs (lib/platform.sh's chmod +a
  # wrappers) within moments of this function returning, and chmod +a
  # resolves the account name to its GeneratedUID through opendirectoryd —
  # a lookup a record dscl just finished writing is not guaranteed to
  # answer the instant dscl returns. Real-world dscl provisioning tools hit
  # this same lag (Chef's own dscl user provider works around it with a
  # multi-second sleep); waiting here, once, at the one place every macOS
  # account this framework creates is born, is cheaper than chasing it back
  # out of whichever grant happens to run first.
  nf_sa_wait_account_resolvable "$name" || {
    NF_SA_FAIL_DETAIL="created ${name} but it never became resolvable to opendirectoryd"
    return 1
  }
}

nf_sa_wait_account_resolvable() {
  local name="$1"
  local waited=0

  nf_sa_priv dscacheutil -flushcache > /dev/null 2>&1 || true
  while [[ -z "$(dscl . -read "/Users/${name}" GeneratedUID 2> /dev/null)" ]]; do
    [[ $waited -ge 5 ]] && return 1
    sleep 1
    waited=$((waited + 1))
  done
}

nf_sa_create_account() {
  if [[ "$NF_OS" == "linux" ]]; then
    nf_sa_create_account_linux "$@"
  else
    nf_sa_create_account_macos "$@"
  fi
}

nf_sa_add_user_to_group() {
  local user="$1" group="$2"

  if [[ "$NF_OS" == "linux" ]]; then
    nf_sa_priv usermod -aG "$group" "$user"
  else
    nf_sa_priv dseditgroup -o edit -a "$user" -t user "$group"
  fi
}

# ─── Hardening (Task 1.4) — re-asserts shape, never the ownership token ────

nf_sa_harden_account_linux() {
  local name="$1"
  local shell

  shell="$(nf_sa_nologin_shell)" || return 1
  nf_sa_priv usermod -s "$shell" -L "$name"
}

nf_sa_harden_account_macos() {
  local name="$1"
  local g

  nf_sa_priv dscl . -create "/Users/${name}" UserShell /usr/bin/false || return 1
  nf_sa_priv dscl . -create "/Users/${name}" Password '*' || return 1
  nf_sa_priv dscl . -create "/Users/${name}" IsHidden 1 || return 1
  for g in admin wheel staff; do
    nf_sa_priv dseditgroup -o edit -d "$name" -t user "$g" > /dev/null 2>&1 || true
  done
}

nf_sa_harden_account() {
  if [[ "$NF_OS" == "linux" ]]; then
    nf_sa_harden_account_linux "$@"
  else
    nf_sa_harden_account_macos "$@"
  fi
}

# ─── Verification (Task 1.5) ────────────────────────────────────────────────

nf_sa_verify_noninteractive_linux() {
  local name="$1"
  local shell shadow_field

  shell="$(getent passwd "$name" | awk -F: '{print $7}')"
  case "$shell" in
    */nologin | */false) : ;;
    *)
      NF_SA_FAIL_DETAIL="shell is '${shell}', not a non-interactive shell"
      return 1
      ;;
  esac

  shadow_field="$(nf_sa_priv getent shadow "$name" | awk -F: '{print $2}')"
  case "$shadow_field" in
    '!'* | '*'*) : ;;
    *)
      NF_SA_FAIL_DETAIL="the account has a usable password hash"
      return 1
      ;;
  esac
}

nf_sa_verify_noninteractive_macos() {
  local name="$1"
  local shell password

  shell="$(nf_sa_dscl_read "/Users/${name}" UserShell)"
  case "$shell" in
    */false | */nologin) : ;;
    *)
      NF_SA_FAIL_DETAIL="UserShell is '${shell}', not a non-interactive shell"
      return 1
      ;;
  esac

  password="$(nf_sa_dscl_read "/Users/${name}" Password)"
  [[ "$password" == '*' ]] || {
    NF_SA_FAIL_DETAIL="Password is not the no-valid-password marker"
    return 1
  }
}

nf_sa_verify_hidden_linux() {
  local name="$1"
  local uid uid_min

  uid="$(nf_sa_account_uid "$name")" || return 1
  uid_min="$(awk '$1 == "UID_MIN" { print $2 }' /etc/login.defs 2> /dev/null)"
  uid_min="${uid_min:-1000}"
  if [[ "$uid" -ge "$uid_min" ]]; then
    NF_SA_FAIL_DETAIL="UID ${uid} is at or above the interactive-account threshold (${uid_min}); AccountsService-backed login managers would list it"
    return 1
  fi
}

nf_sa_verify_hidden_macos() {
  local name="$1"
  local uid hidden

  uid="$(nf_sa_dscl_read "/Users/${name}" UniqueID)"
  if [[ -z "$uid" || "$uid" -ge 500 ]]; then
    NF_SA_FAIL_DETAIL="UniqueID ${uid} is not below the Hide500Users threshold"
    return 1
  fi
  hidden="$(nf_sa_dscl_read "/Users/${name}" IsHidden)"
  [[ "$hidden" == "1" ]] || {
    NF_SA_FAIL_DETAIL="IsHidden is not set"
    return 1
  }
}

# A real `su -` attempt: the login shell is what a login manager or an
# interactive sign-in would invoke, so a refusal here is evidence of the
# scenario, not an inspection of a field that is merely supposed to produce
# that refusal. sudo -n avoids ever blocking on a password prompt; nologin
# and /usr/bin/false both refuse before that would matter.
nf_sa_verify_login_refused() {
  local name="$1"

  ! sudo -n su - "$name" -c true > /dev/null 2>&1
}

nf_service_account_verify() {
  local verify_noninteractive verify_hidden

  if [[ "$NF_OS" == "linux" ]]; then
    verify_noninteractive=nf_sa_verify_noninteractive_linux
    verify_hidden=nf_sa_verify_hidden_linux
  else
    verify_noninteractive=nf_sa_verify_noninteractive_macos
    verify_hidden=nf_sa_verify_hidden_macos
  fi

  if ! nf_sa_account_exists "$NF_SERVICE_ACCOUNT_NAME"; then
    NF_SA_FAIL_REASON="verification_failed"
    NF_SA_FAIL_DETAIL="the account does not exist after provisioning"
    return 1
  fi
  if ! "$verify_noninteractive" "$NF_SERVICE_ACCOUNT_NAME"; then
    NF_SA_FAIL_REASON="verification_failed"
    return 1
  fi
  if ! "$verify_hidden" "$NF_SERVICE_ACCOUNT_NAME"; then
    NF_SA_FAIL_REASON="verification_failed"
    return 1
  fi
  if ! nf_sa_verify_login_refused "$NF_SERVICE_ACCOUNT_NAME"; then
    NF_SA_FAIL_REASON="verification_failed"
    NF_SA_FAIL_DETAIL="an interactive login attempt as the service account was not refused"
    return 1
  fi
}

# ─── State directory (Task 1.9) ─────────────────────────────────────────────

nf_sa_priv_write_file() {
  local path="$1" content="$2"

  printf '%s' "$content" | nf_sa_priv tee "$path" > /dev/null
}

nf_service_account_ensure_state_dir() {
  local dir="$NF_SERVICE_ACCOUNT_HOME"
  local token

  if [[ -e "$dir" ]]; then
    if nf_sa_verify_state_dir_owned "$dir"; then
      nf_sa_priv chown "${NF_SERVICE_ACCOUNT_NAME}:${NF_SERVICE_ACCOUNT_GROUP}" "$dir" || {
        NF_SA_FAIL_REASON="state_dir_failed"
        return 1
      }
      nf_sa_priv chmod 700 "$dir" || {
        NF_SA_FAIL_REASON="state_dir_failed"
        return 1
      }
      return 0
    fi
    log_warn "Left ${dir} in place because ${NF_SA_FAIL_DETAIL}."
    NF_SA_FAIL_REASON="state_dir_failed"
    NF_SA_FAIL_DETAIL="an existing path at ${dir} is not provably Novel Forge's state directory (${NF_SA_FAIL_DETAIL}); refusing to reuse or modify it"
    return 1
  fi

  nf_sa_priv mkdir -p "$dir" || {
    NF_SA_FAIL_REASON="state_dir_failed"
    NF_SA_FAIL_DETAIL="could not create ${dir}"
    return 1
  }
  nf_sa_priv chown "${NF_SERVICE_ACCOUNT_NAME}:${NF_SERVICE_ACCOUNT_GROUP}" "$dir" || {
    NF_SA_FAIL_REASON="state_dir_failed"
    return 1
  }
  nf_sa_priv chmod 700 "$dir" || {
    NF_SA_FAIL_REASON="state_dir_failed"
    return 1
  }
  token="$(nf_sa_generate_token)"
  nf_sa_priv_write_file "${dir}/.novel-forge-owner" "$token" || {
    NF_SA_FAIL_REASON="state_dir_failed"
    NF_SA_FAIL_DETAIL="could not write the ownership marker inside ${dir}"
    return 1
  }
  marker_set owned_service_account_state_dir "$dir" || return 1
  marker_set owned_service_account_state_token "$token" || return 1
}

# ─── OpenCode credential staging ────────────────────────────────────────────
#
# The managed OpenCode service runs with HOME pointed at this account's own
# state directory (setup.sh's __AGENT_HOME__ substitution — see
# services/novel-forge-opencode.service's header), because OpenCode calls
# chmod(2) on its own state files and chmod requires ownership, which an ACL
# write grant on the author's XDG tree cannot satisfy. That leaves the
# account unable to reach the credential `opencode auth login` wrote to the
# AUTHOR's ${HOME}/.local/share/opencode/auth.json: it is no longer under
# this account's own HOME at all. This stages a private copy so the managed
# service has one of its own.
#
# This is a COPY, not a live link, and goes stale the moment the author
# re-authenticates. There is no sync daemon and none is planned; the only
# thing that refreshes the copy is re-running this function, which is why
# install, --repair, and every upgrade (via migrate_0_13_0_service_account_
# home) call it on every single run rather than once at provisioning time.
#
# Absence of a source credential is reported, not fatal: preflight already
# refuses a fresh install over exactly that condition before any of this
# runs, so the only way to reach this function with no credential present
# is an existing install whose author later removed it — a --repair or
# --upgrade should still finish and say so, not abort over a condition the
# author may fix afterward with nothing more to reinstall.
#
# Idempotent: install -d/-m/-o on an already-correct directory only
# re-asserts its shape, and the tmp-file-then-rename below overwrites
# whatever copy a previous run staged.
nf_service_account_stage_opencode_credential() {
  local account="$NF_SERVICE_ACCOUNT_NAME"
  local group="$NF_SERVICE_ACCOUNT_GROUP"
  local home="$NF_SERVICE_ACCOUNT_HOME"
  local source="${HOME}/.local/share/opencode/auth.json"
  local dest_dir="${home}/.local/share/opencode"
  local dest="${dest_dir}/auth.json"
  local tmp="${dest}.$$"

  NF_SA_CREDENTIAL_STAGE_RESULT=""
  NF_SA_FAIL_REASON=""
  NF_SA_FAIL_DETAIL=""

  if [[ ! -f "$source" ]]; then
    NF_SA_CREDENTIAL_STAGE_RESULT="absent"
    log_warn "No OpenCode provider credential at ${source}; the managed service will start with none until you run 'opencode auth login' and re-run setup or --repair."
    return 0
  fi

  # install -d only sets ownership/mode on the directory named, not on any
  # parent component it creates mkdir -p-style alongside it (confirmed
  # against a real run: .local and .local/share were left root-owned here
  # before the chown -R below existed, and OpenCode then failed with EACCES
  # creating .local/state next to the directory this stages into) — the
  # whole ${home}/.local subtree has to be the account's, not merely this
  # one directory, before the service ever starts.
  nf_sa_priv install -d -o "$account" -g "$group" -m 700 "$dest_dir" || {
    NF_SA_CREDENTIAL_STAGE_RESULT="failed"
    NF_SA_FAIL_REASON="credential_stage_failed"
    NF_SA_FAIL_DETAIL="could not create ${dest_dir}"
    return 1
  }
  nf_sa_priv chown -R "${account}:${group}" "${home}/.local" || {
    NF_SA_CREDENTIAL_STAGE_RESULT="failed"
    NF_SA_FAIL_REASON="credential_stage_failed"
    NF_SA_FAIL_DETAIL="could not set ${account} ownership on ${home}/.local"
    return 1
  }

  # Staged under a temp name and locked down before the rename that makes it
  # visible as auth.json, rather than copied directly over the final name:
  # the credential is never reachable under its real filename at a mode
  # wider than 600.
  nf_sa_priv cp "$source" "$tmp" || {
    NF_SA_CREDENTIAL_STAGE_RESULT="failed"
    NF_SA_FAIL_REASON="credential_stage_failed"
    NF_SA_FAIL_DETAIL="could not copy ${source}"
    return 1
  }
  nf_sa_priv chown "${account}:${group}" "$tmp" || {
    nf_sa_priv rm -f "$tmp"
    NF_SA_CREDENTIAL_STAGE_RESULT="failed"
    NF_SA_FAIL_REASON="credential_stage_failed"
    NF_SA_FAIL_DETAIL="could not set ${account} ownership on the staged credential"
    return 1
  }
  nf_sa_priv chmod 600 "$tmp" || {
    nf_sa_priv rm -f "$tmp"
    NF_SA_CREDENTIAL_STAGE_RESULT="failed"
    NF_SA_FAIL_REASON="credential_stage_failed"
    NF_SA_FAIL_DETAIL="could not set mode 600 on the staged credential"
    return 1
  }
  nf_sa_priv mv -f "$tmp" "$dest" || {
    nf_sa_priv rm -f "$tmp"
    NF_SA_CREDENTIAL_STAGE_RESULT="failed"
    NF_SA_FAIL_REASON="credential_stage_failed"
    NF_SA_FAIL_DETAIL="could not move the staged credential into place at ${dest}"
    return 1
  }

  NF_SA_CREDENTIAL_STAGE_RESULT="staged"
  log_ok "Staged a copy of the OpenCode provider credential for ${account}."
}

# ─── novel-forge-status group (Task 1.7) ────────────────────────────────────

nf_service_account_ensure_status_group() {
  local group="$NF_SERVICE_STATUS_GROUP"
  local gid author

  if nf_sa_group_exists "$group"; then
    if ! nf_sa_verify_group_owned "$group" owned_service_status_group_gid; then
      NF_SA_FAIL_REASON="name_conflict"
      NF_SA_FAIL_DETAIL="a group named ${group} already exists but ${NF_SA_FAIL_DETAIL}"
      return 1
    fi
  else
    nf_sa_create_group "$group" || {
      NF_SA_FAIL_REASON="creation_failed"
      NF_SA_FAIL_DETAIL="could not create group ${group}"
      return 1
    }
    gid="$(nf_sa_group_gid "$group")" || {
      NF_SA_FAIL_REASON="verification_failed"
      NF_SA_FAIL_DETAIL="created group ${group} but could not read back its GID"
      return 1
    }
    marker_set owned_service_status_group_gid "$gid" || return 1
    marker_set owned_service_status_group_name "$group" || return 1
  fi

  author="$(id -un)"
  nf_sa_add_user_to_group "$author" "$group" || {
    NF_SA_FAIL_REASON="creation_failed"
    NF_SA_FAIL_DETAIL="could not add ${author} to ${group}"
    return 1
  }
}

# ─── Orchestration ───────────────────────────────────────────────────────────

# Creates the service account (and its primary group) if absent, or
# re-hardens it in place if it already exists and verifies as Novel-Forge-
# owned. An account that exists under the expected name but does not verify
# is a fail-closed installation blocker (Task 1.6 / the ownership-proof
# requirement's name-collision scenario): it is left completely untouched.
nf_service_account_ensure() {
  local token uid group_gid

  NF_SA_FAIL_REASON=""
  NF_SA_FAIL_DETAIL=""
  NF_SERVICE_ACCOUNT_RESULT=""

  nf_sa_have_privilege || {
    NF_SA_FAIL_REASON="missing_privilege"
    NF_SA_FAIL_DETAIL="no administrator privilege is available (not root, and no sudo binary found)"
    return 1
  }
  nf_sa_tooling_ok || {
    NF_SA_FAIL_REASON="missing_tooling"
    return 1
  }

  if nf_sa_verify_account_owned "$NF_SERVICE_ACCOUNT_NAME"; then
    if ! nf_sa_verify_group_owned "$NF_SERVICE_ACCOUNT_GROUP" owned_service_account_group_gid; then
      NF_SA_FAIL_REASON="name_conflict"
      NF_SA_FAIL_DETAIL="the service account verifies but its primary group ${NF_SERVICE_ACCOUNT_GROUP} does not (${NF_SA_FAIL_DETAIL})"
      return 1
    fi
    nf_sa_harden_account "$NF_SERVICE_ACCOUNT_NAME" || {
      NF_SA_FAIL_REASON="creation_failed"
      NF_SA_FAIL_DETAIL="could not re-harden the existing service account"
      return 1
    }
    NF_SERVICE_ACCOUNT_RESULT="hardened"
  elif [[ "$NF_SA_OWNERSHIP_STATE" == "absent" ]]; then
    token="$(nf_sa_generate_token)"
    nf_sa_create_account "$NF_SERVICE_ACCOUNT_NAME" "$NF_SERVICE_ACCOUNT_GROUP" \
      "$NF_SERVICE_ACCOUNT_HOME" "$token" || {
      [[ -n "$NF_SA_FAIL_REASON" ]] || NF_SA_FAIL_REASON="creation_failed"
      return 1
    }
    uid="$(nf_sa_account_uid "$NF_SERVICE_ACCOUNT_NAME")" || {
      NF_SA_FAIL_REASON="verification_failed"
      NF_SA_FAIL_DETAIL="created the account but could not read back its UID"
      return 1
    }
    group_gid="$(nf_sa_group_gid "$NF_SERVICE_ACCOUNT_GROUP")" || {
      NF_SA_FAIL_REASON="verification_failed"
      NF_SA_FAIL_DETAIL="created the primary group but could not read back its GID"
      return 1
    }
    marker_set owned_service_account_name "$NF_SERVICE_ACCOUNT_NAME" || return 1
    marker_set owned_service_account_token "$token" || return 1
    marker_set owned_service_account_uid "$uid" || return 1
    marker_set owned_service_account_group_gid "$group_gid" || return 1
    NF_SERVICE_ACCOUNT_RESULT="created"
  else
    NF_SA_FAIL_REASON="name_conflict"
    NF_SA_FAIL_DETAIL="an account named ${NF_SERVICE_ACCOUNT_NAME} already exists but ${NF_SA_FAIL_DETAIL}"
    return 1
  fi

  nf_service_account_ensure_state_dir || return 1
  nf_service_account_ensure_status_group || return 1
  nf_service_account_verify
}
