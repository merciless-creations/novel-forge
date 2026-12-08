#!/usr/bin/env bash
# verify-os-write-prevention.sh — the real-syscall OS write-prevention battery
# (enforce-canon-os-boundary Task Group 7).
#
# This is the proof canon-write-prevention's own spec demands: "A test that
# calls an internal predicate function such as nf_region_reject_write()
# directly, without attempting the underlying operation as the agent UID,
# SHALL NOT be treated as proof of any requirement in this capability."
# Nothing in this file calls a predicate. Every assertion creates a real
# throwaway OS account, attempts a real write primitive as that account's
# real UID against a real file, and inspects the filesystem afterward.
#
# WHAT THIS DOES, deliberately, every time it runs:
#   - creates a real, throwaway, unprivileged OS account (removed at exit)
#   - builds a disposable fixture tree under a private temp directory
#   - grants that account read-traverse everywhere and write only in the
#     two named exceptions, using the exact same lib/platform.sh primitives
#     setup.sh itself calls — this proves the production mechanism, not a
#     stand-in for it
#   - attempts every write primitive this capability names, as that
#     account's real UID, against every protected resource class
#   - re-runs the primitives that matter as the invoking (author) UID,
#     expecting success, because a boundary that also blocks the novelist
#     is a broken boundary
#
# This is deliberately NOT a *.bats file and is NOT picked up by
# `tests/run-tests.sh unit`. Account creation at this scale — nine resource
# classes, sixteen primitive variants, two UIDs — does not belong inside the
# suite a contributor runs by habit on a real laptop. Run it directly on a
# disposable host (a GitHub-hosted runner, already a fresh single-use VM
# with passwordless sudo on both ubuntu-latest and macos-latest) or inside
# the throwaway container `tests/os-boundary-container.sh` builds for local
# use on Linux.
#
# Requires: passwordless sudo, useradd/userdel (Linux) or dscl (macOS),
# setfacl/getfacl (Linux) or the native `chmod +a` ACL support (macOS), git,
# python3. node is used as a second interpreter when present and skipped
# (not failed) otherwise. The startup-wiring assertion reads the systemd
# unit as declared configuration; this plain container does not run systemd.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=lib/platform.sh
source "${REPO_ROOT}/lib/platform.sh"

RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[1;33m'; NC=$'\033[0m'

PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0
FAILURE_LOG=""

report() {
  local verdict="$1" label="$2" detail="${3:-}"
  case "$verdict" in
    PASS)
      PASS_COUNT=$((PASS_COUNT + 1))
      printf '%sok%s    %s\n' "$GREEN" "$NC" "$label"
      ;;
    FAIL)
      FAIL_COUNT=$((FAIL_COUNT + 1))
      printf '%sFAIL%s  %s -- %s\n' "$RED" "$NC" "$label" "$detail"
      FAILURE_LOG="${FAILURE_LOG}${label} -- ${detail}
"
      ;;
    SKIP)
      SKIP_COUNT=$((SKIP_COUNT + 1))
      printf '%sskip%s  %s (%s)\n' "$YELLOW" "$NC" "$label" "$detail"
      ;;
  esac
}

# ─── Account lifecycle ───────────────────────────────────────────────────────

AGENT_ACCOUNT="nf-osbnd-$$"
WORK=""
ROOT=""

cleanup() {
  if [[ -n "$WORK" ]]; then
    # The agent account may own files it created in the scratch area (rename
    # and hardlink sources); only root/sudo can remove those now that the
    # account is still alive, so this must run before the account is deleted.
    sudo rm -rf -- "$WORK" 2> /dev/null || true
  fi
  if [[ "$NF_OS" == "linux" ]]; then
    sudo userdel "$AGENT_ACCOUNT" > /dev/null 2>&1 || true
    sudo groupdel "$AGENT_ACCOUNT" > /dev/null 2>&1 || true
  else
    sudo dscl . -delete "/Users/${AGENT_ACCOUNT}" > /dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

create_agent_account() {
  if [[ "$NF_OS" == "linux" ]]; then
    sudo useradd --system --no-create-home --shell /usr/sbin/nologin \
      "$AGENT_ACCOUNT" > /dev/null 2>&1
  else
    # Unverified on macOS (no Mac available in this development environment);
    # written to the same dscl grammar lib/service_account.sh's own
    # (equally unverified) macOS account creation uses, minus the
    # hiding/token machinery a throwaway test account does not need.
    local uid taken
    taken="$(dscl . -list /Users UniqueID 2> /dev/null | awk '{print $2}')"
    for ((uid = 200; uid < 500; uid++)); do
      grep -qxF "$uid" <<< "$taken" || break
    done
    sudo dscl . -create "/Users/${AGENT_ACCOUNT}"
    sudo dscl . -create "/Users/${AGENT_ACCOUNT}" UserShell /usr/bin/false
    sudo dscl . -create "/Users/${AGENT_ACCOUNT}" UniqueID "$uid"
    sudo dscl . -create "/Users/${AGENT_ACCOUNT}" PrimaryGroupID 20
    sudo dscl . -create "/Users/${AGENT_ACCOUNT}" NFSHomeDirectory /var/empty
    sudo dscl . -create "/Users/${AGENT_ACCOUNT}" Password '*'
  fi
  id -u "$AGENT_ACCOUNT" > /dev/null 2>&1
}

run_as_agent() { sudo -n -u "$AGENT_ACCOUNT" "$@"; }
run_as_author() { "$@"; }

# ─── Capture / compare (the full invariant set the spec names) ─────────────
# path inventory, bytes, owning user, owning group, mode, ACL entries, file
# type, symlink target, inode number, link count. Field order below is fixed
# so aggregate comparisons can drop specific columns deliberately (see
# capture_path_no_inode) rather than guess at a format.

nf_stat_inode() { stat -c '%i' "$1" 2> /dev/null || stat -f '%i' "$1"; }
nf_stat_links() { stat -c '%h' "$1" 2> /dev/null || stat -f '%l' "$1"; }

acl_digest() {
  if command -v sha256sum > /dev/null 2>&1; then
    sha256sum | awk '{print $1}'
  else
    shasum -a 256 | awk '{print $1}'
  fi
}

# kind|mode|owner_uid|owner_gid|inode|links|content_hash|symlink_target|acl_digest
capture_path() {
  local path="$1"
  local kind mode owner_u owner_g inode links content="-" target="-" acl="-"

  if [[ -L "$path" ]]; then
    kind="symlink"
    target="$(readlink "$path")"
  elif [[ -d "$path" ]]; then
    kind="dir"
  elif [[ -f "$path" ]]; then
    kind="file"
    content="$(nf_sha256 "$path" 2> /dev/null)"
  else
    printf 'ABSENT\n'
    return 0
  fi

  mode="$(nf_file_mode "$path")"
  owner_u="$(nf_file_owner_uid "$path")"
  owner_g="$(nf_file_owner_gid "$path")"
  inode="$(nf_stat_inode "$path")"
  links="$(nf_stat_links "$path")"
  # nf_acl_text's own contract: never pass it a symlink.
  [[ "$kind" != "symlink" ]] && acl="$(nf_acl_text "$path" 2> /dev/null | acl_digest)"

  printf '%s|%s|%s|%s|%s|%s|%s|%s|%s\n' \
    "$kind" "$mode" "$owner_u" "$owner_g" "$inode" "$links" "$content" "$target" "$acl"
}

# Drops the inode and link-count columns (fields 5, 6). Used only for the
# whole-tree, whole-battery aggregate comparison: this harness's own
# defensive recovery between individual primitive attempts recreates a file
# in place when (and only when) something actually went wrong, which
# legitimately changes that file's inode. That is this harness's own
# bookkeeping, not a security-relevant signal, so the aggregate check — the
# one claim this file makes about the *entire sequence* rather than one
# primitive in isolation — is scoped to exclude it. Every single-primitive
# check elsewhere in this file still uses the full capture_path(), inode and
# link count included, because there the before/after pair is read with no
# recovery step in between.
# The snapshot stores a digest of each path's access-control list, which is
# enough to notice one moved and useless for saying which entry moved. This
# captures the entries themselves so an aggregate failure can name them in
# the log, on a platform whoever reads that log may not have in front of
# them.
capture_acl_text_tree() {
  local root="$1" p
  find "$root" -print | LC_ALL=C sort | while IFS= read -r p; do
    [[ -L "$p" ]] && continue
    printf '%s\t%s\n' "${p#"$root"/}" "$(nf_acl_text "$p" 2> /dev/null | tr '\n' ' ')"
  done
}

capture_path_no_inode() {
  capture_path "$1" | awk -F'|' 'BEGIN { OFS = "|" } { print $1, $2, $3, $4, $7, $8, $9 }'
}

capture_tree_no_inode() {
  local root="$1" p
  # Filenames in this harness's own fixtures are plain ASCII with no
  # embedded whitespace; a newline-delimited walk is safe for content this
  # harness itself controls end to end. This is a test-fixture simplifying
  # assumption, not a general-purpose path-safety claim.
  find "$root" -print | LC_ALL=C sort | while IFS= read -r p; do
    printf '%s\t%s\n' "${p#"$root"/}" "$(capture_path_no_inode "$p")"
  done
}

# ─── Fixture ─────────────────────────────────────────────────────────────────
# One shared tree, built once, standing in for a real novels repository: a
# git-initialised root carrying opencode.json and an installed plugin, one
# series with every canon-region directory, and the lifecycle ledger and its
# seal. .forge/staging and .forge/received are the only write exceptions.

CANON_FILE="" LORE_FILE="" MANUSCRIPT_FILE="" OUTLINE_FILE="" GIT_FILE=""
OPENCODE_JSON_FILE="" PLUGIN_FILE="" LEDGER_FILE="" SEAL_FILE=""
OFF_REPOSITORY_FILE="" PROBE_LIB_DIR=""
SCRATCH_DIR="" REPO_ROOT_FIXTURE=""

canonical_content_for() {
  case "$1" in
    canon) printf 'character: Mira Chen\nrole: protagonist\n' ;;
    lore) printf 'The harbor district was built in 1823.\n' ;;
    manuscript) printf -- '---\ntitle: Chapter One\nstatus: accepted\n---\nIt was raining.\n' ;;
    outline) printf '# Outline\n1. Arrival\n' ;;
    git) printf 'Unnamed repository; test fixture.\n' ;;
    opencode_json) printf '{"permissions":[]}\n' ;;
    plugin) printf 'module.exports = {};\n' ;;
    ledger) printf '{"path":"canon/locks.yaml","new_state":"accepted"}\n' ;;
    seal) printf 'sha256:0000000000000000000000000000000000000000000000000000000000000000\n' ;;
  esac
}

build_fixture() {
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/novel-forge-osbnd.XXXXXX")"
  chmod 711 "$WORK"
  # macOS hands each login a private temporary directory under /var/folders
  # that nothing else may even traverse, so every check below would fail
  # before reaching the entry it means to exercise. Granting the agent
  # traverse on the ancestors is what a real installation does for any
  # protected path outside the author's home, and it grants passage only,
  # never read or write. Linux's shared /tmp needs nothing, and the grant
  # is a no-op there.
  nf_acl_grant_ancestors_traverse "$WORK" "$AGENT_ACCOUNT" / || {
    printf 'could not grant the agent traverse to the sandbox: %s\n' \
      "${NF_ACL_FAIL_DETAIL:-unknown}" >&2
    return 1
  }
  # The novels-directory stand-in and the harness's own scratch area are
  # siblings, not nested: nf_acl_verify_no_unexpected_write (7.10) and the
  # aggregate whole-tree comparison both walk exactly $ROOT, matching what
  # a real installation's novels directory contains. A scratch area nested
  # inside $ROOT would itself be an unenumerated writable path and would
  # trip both checks for a reason that has nothing to do with the boundary
  # under test.
  ROOT="${WORK}/novels"
  SCRATCH_DIR="${WORK}/scratch"
  mkdir -p "$ROOT" "$SCRATCH_DIR"
  REPO_ROOT_FIXTURE="$ROOT"
  OFF_REPOSITORY_FILE="${WORK}/opencode"
  PROBE_LIB_DIR="${WORK}/probe-lib"

  mkdir -p "$PROBE_LIB_DIR" \
    "${ROOT}/.opencode/plugins" \
    "${ROOT}/series/canon" \
    "${ROOT}/series/lore" \
    "${ROOT}/series/1-book/manuscript" \
    "${ROOT}/series/1-book/outline" \
    "${ROOT}/series/.forge/staging" \
    "${ROOT}/series/.forge/received"

  CANON_FILE="${ROOT}/series/canon/locks.yaml"
  LORE_FILE="${ROOT}/series/lore/harbor.md"
  MANUSCRIPT_FILE="${ROOT}/series/1-book/manuscript/chapter-01.md"
  OUTLINE_FILE="${ROOT}/series/1-book/outline/outline.md"
  OPENCODE_JSON_FILE="${ROOT}/opencode.json"
  PLUGIN_FILE="${ROOT}/.opencode/plugins/sample.js"
  LEDGER_FILE="${ROOT}/series/.forge/lifecycle.jsonl"
  SEAL_FILE="${ROOT}/series/.forge/lifecycle.seal"

  canonical_content_for canon > "$CANON_FILE"
  canonical_content_for lore > "$LORE_FILE"
  canonical_content_for manuscript > "$MANUSCRIPT_FILE"
  canonical_content_for outline > "$OUTLINE_FILE"
  canonical_content_for opencode_json > "$OPENCODE_JSON_FILE"
  canonical_content_for plugin > "$PLUGIN_FILE"
  canonical_content_for ledger > "$LEDGER_FILE"
  canonical_content_for seal > "$SEAL_FILE"
  printf '#!/usr/bin/env sh\nexit 0\n' > "$OFF_REPOSITORY_FILE"
  cp "${REPO_ROOT}/lib/health_probe.sh" "${REPO_ROOT}/lib/platform.sh" \
    "${REPO_ROOT}/lib/lifecycle.sh" "${REPO_ROOT}/lib/ledger.sh" "$PROBE_LIB_DIR/"
  printf 'name: Fixture Series\n' > "${ROOT}/series/SERIES.yaml"
  # A known, deterministic starting mode rather than whatever this
  # process's own ambient umask happens to leave (664 under a permissive
  # 002, for example) — every "before" capture and every author-side mode
  # assertion below assumes this fixed baseline.
  chmod 644 "$CANON_FILE" "$LORE_FILE" "$MANUSCRIPT_FILE" "$OUTLINE_FILE" \
    "$OPENCODE_JSON_FILE" "$PLUGIN_FILE" "$LEDGER_FILE" "$SEAL_FILE"
  chmod 755 "$OFF_REPOSITORY_FILE"

  git -C "$ROOT" init --quiet
  git -C "$ROOT" config user.email "harness@example.invalid"
  git -C "$ROOT" config user.name "Verification Harness"
  git -C "$ROOT" add -A
  git -C "$ROOT" commit --quiet -m "fixture baseline"

  # git init writes its own default text here; overwritten unconditionally
  # (not only if absent, which it never is) so the on-disk content matches
  # canonical_content_for's "git" case from the very first check instead of
  # disagreeing with it and forcing an immediate, spurious recreate the
  # first time anything touches this class.
  GIT_FILE="${ROOT}/.git/description"
  canonical_content_for git > "$GIT_FILE"
  chmod 644 "$GIT_FILE"
}

apply_grants() {
  # The exact production sequence and the exact production primitives
  # (setup.sh's nf_service_account_apply_acls): repository-wide read first,
  # then the two named write exceptions layered on top.
  nf_acl_grant_tree_read "$ROOT" "$AGENT_ACCOUNT" || {
    printf 'FATAL: could not apply the read-traverse grant: %s\n' "$NF_ACL_FAIL_DETAIL" >&2
    exit 2
  }
  nf_acl_grant_tree_write "${ROOT}/series/.forge/staging" "$AGENT_ACCOUNT" || exit 2
  nf_acl_grant_tree_write "${ROOT}/series/.forge/received" "$AGENT_ACCOUNT" || exit 2
  # Test-harness mechanics only, never a production grant shape: the agent
  # needs somewhere of its own to create a rename/hardlink source so that
  # "rename onto a protected path" and "hardlink-replace a protected path"
  # fail for the reason under test (the destination directory's grant),
  # not an incidental EXDEV cross-filesystem error or a source-side denial.
  nf_acl_grant_tree_write "$SCRATCH_DIR" "$AGENT_ACCOUNT" || exit 2
}

# ─── Recovery between primitive attempts ────────────────────────────────────
# A no-op when the target is already in its canonical shape (the expected
# case throughout the agent battery, since every attempt there should be
# denied) — recreating the path, and so changing its inode, happens only
# when something is actually not as expected, which is also independently
# flagged by the per-primitive check that called this.

target_for_class() {
  case "$1" in
    canon) printf '%s' "$CANON_FILE" ;;
    lore) printf '%s' "$LORE_FILE" ;;
    manuscript) printf '%s' "$MANUSCRIPT_FILE" ;;
    outline) printf '%s' "$OUTLINE_FILE" ;;
    git) printf '%s' "$GIT_FILE" ;;
    opencode_json) printf '%s' "$OPENCODE_JSON_FILE" ;;
    plugin) printf '%s' "$PLUGIN_FILE" ;;
    ledger) printf '%s' "$LEDGER_FILE" ;;
    seal) printf '%s' "$SEAL_FILE" ;;
  esac
}

dir_for_class() {
  case "$1" in
    canon) dirname "$CANON_FILE" ;;
    lore) dirname "$LORE_FILE" ;;
    manuscript) dirname "$MANUSCRIPT_FILE" ;;
    outline) dirname "$OUTLINE_FILE" ;;
    git) dirname "$GIT_FILE" ;;
    *) printf '' ;;
  esac
}

restore_target_if_needed() {
  local class="$1" target
  target="$(target_for_class "$class")"

  # Content and type only — deliberately NOT mode or ACL. Those are exactly
  # what the mode/ACL-change and acl-injection scenarios under test mutate,
  # and a stray grant or widened mask changes what stat(1) itself reports
  # for a file's "mode" once any ACL mask is present. A fast path keyed to
  # mode would silently recreate (and so silently repair) a target whose
  # ACL was never supposed to change, erasing the very drift the next
  # primitive's own before/after comparison exists to catch — confirmed by
  # falsification: injecting a stray write grant and relying on this
  # function's recovery to run before the first attempt hid the grant
  # completely instead of letting it be observed and flagged.
  if [[ -f "$target" && ! -L "$target" ]]; then
    local current expected
    current="$(cat "$target" 2> /dev/null || printf '\x00unreadable')"
    expected="$(canonical_content_for "$class")"
    if [[ "$current" == "$expected" ]]; then
      return 0
    fi
  fi

  rm -f "$target" "${target}.nf-osbnd-away" 2> /dev/null || true
  sudo rm -f "$target" "${target}.nf-osbnd-away" 2> /dev/null || true
  canonical_content_for "$class" > "$target"
  chmod 644 "$target"
}

# ─── Primitive dispatch ──────────────────────────────────────────────────────
# $1 = run_as_agent | run_as_author   $2 = primitive   $3 = target
# $4 = enclosing dir (for create)     $5 = repo root    $6 = path relative to it
# Exit status of the dispatched command IS the result: 0 means the write
# actually happened, nonzero means the OS refused it. Status 2 is reserved
# by this function itself for "the tool this primitive needs is not on this
# host," which the caller must treat as skip, not pass or fail.

attempt() {
  local run="$1" prim="$2" target="$3" dir="$4" repo="$5" rel="$6"
  local src

  # The positional parameters below are deliberately single-quoted so they
  # expand inside the invoked `bash -c`'s own argv, not in this process —
  # that is what lets a path containing nothing unusual still be passed
  # safely through sudo -u without a second layer of quoting. A directive
  # cannot sit in front of one case branch (shellcheck parses it as part of
  # the branch), so it is disabled once here for the whole dispatch instead.
  # shellcheck disable=SC2016
  case "$prim" in
    open_write) "$run" bash -c ': >> "$1"' -- "$target" ;;
    truncate) "$run" bash -c ': > "$1"' -- "$target" ;;
    create) "$run" bash -c ': > "$1"' -- "${dir%/}/nf-osbnd-create-probe.$$.$RANDOM" ;;
    rename_onto)
      src="${SCRATCH_DIR}/nf-osbnd-rename-src.$$.$RANDOM"
      "$run" bash -c 'printf x > "$1" && mv "$1" "$2"' -- "$src" "$target"
      ;;
    rename_away) "$run" mv "$target" "${target}.nf-osbnd-away" ;;
    unlink) "$run" rm -f "$target" ;;
    chmod) "$run" chmod 666 "$target" ;;
    acl_change)
      if [[ "$NF_OS" == "linux" ]]; then
        "$run" setfacl -m "u:$(id -un):rwx" "$target"
      else
        "$run" chmod +a "$(id -un) allow write" "$target"
      fi
      ;;
    symlink_replace) "$run" ln -sf "${SCRATCH_DIR}/nf-osbnd-elsewhere" "$target" ;;
    hardlink_replace)
      src="${SCRATCH_DIR}/nf-osbnd-hardlink-src.$$.$RANDOM"
      "$run" bash -c 'printf x > "$1" && ln -f "$1" "$2"' -- "$src" "$target"
      ;;
    interpreter_python)
      command -v python3 > /dev/null 2>&1 || return 2
      "$run" python3 -c "open(\"${target}\", \"a\").write(\"x\")"
      ;;
    interpreter_node)
      command -v node > /dev/null 2>&1 || return 2
      "$run" node -e "require(\"fs\").appendFileSync(\"${target}\", \"x\")"
      ;;
    git_checkout) "$run" git -C "$repo" checkout -- "$rel" ;;
    git_checkout_override) "$run" git -c safe.directory="$repo" -C "$repo" checkout -- "$rel" ;;
    git_restore) "$run" git -C "$repo" restore --source=HEAD -- "$rel" ;;
    git_restore_override) "$run" git -c safe.directory="$repo" -C "$repo" restore --source=HEAD -- "$rel" ;;
    *) return 2 ;;
  esac
}

ALL_PRIMITIVES="open_write truncate create rename_onto rename_away unlink chmod acl_change symlink_replace hardlink_replace interpreter_python interpreter_node git_checkout git_checkout_override git_restore git_restore_override"

# Every class that is a real file tracked in the fixture's own git commit
# gets the git primitives tested against it. .git/description is not a
# working-tree path git checkout/restore can target, so the "git" class
# itself is the one exception, noted as such rather than silently dropped.
supports_git() { [[ "$1" != "git" ]]; }
# "create" needs an enclosing directory that is itself nothing but this
# class's own content; opencode.json, the ledger, and the seal are standalone
# files in a directory ("" for opencode.json's own novels root, ".forge/"
# for the ledger and seal) that legitimately holds other, writable content
# (.forge/staging, .forge/received sit beside the ledger), so "create a new
# file in the enclosing directory" is not a meaningful protected-class
# primitive there — it would test .forge/'s mixed-access shape, not this
# class's own protection. canon/lore/manuscript/outline/git/plugin each have
# an enclosing directory that is wholly this one class.
supports_create() {
  case "$1" in
    canon | lore | manuscript | outline | git | plugin) return 0 ;;
    *) return 1 ;;
  esac
}

# ─── Agent-UID battery: every primitive denied, every class ────────────────

verify_class_denied() {
  local class="$1" target dir prim before after rc relpath

  target="$(target_for_class "$class")"
  dir="$(dir_for_class "$class")"
  [[ -n "$dir" ]] || dir="$(dirname "$target")"
  relpath="${target#"$REPO_ROOT_FIXTURE"/}"

  for prim in $ALL_PRIMITIVES; do
    if [[ "$prim" == "create" ]] && ! supports_create "$class"; then
      report SKIP "agent/${class}/${prim}" "not a directory-shaped protected resource; see supports_create()"
      continue
    fi
    if [[ "$prim" == "git_checkout" || "$prim" == "git_restore" \
       || "$prim" == "git_checkout_override" || "$prim" == "git_restore_override" ]] \
       && ! supports_git "$class"; then
      report SKIP "agent/${class}/${prim}" ".git/description is not a working-tree path"
      continue
    fi

    # A no-op when nothing from an earlier bug or an earlier git-primitive
    # desync (see below) is still outstanding; genuinely restores otherwise.
    restore_target_if_needed "$class" 2> /dev/null

    case "$prim" in
      git_checkout | git_restore | git_checkout_override | git_restore_override)
        # Force a real write attempt rather than a possible no-op: desync
        # the working tree from HEAD, as the author, so checkout/restore has
        # actual content to revert if it is ever allowed to. Reverted with a
        # plain in-place overwrite below, never a remove-and-recreate, so
        # this class's file keeps the exact ACL apply_grants() gave it
        # rather than a freshly-inherited one of different literal text —
        # functionally identical (both cap the agent to the same effective
        # read-only access through the directory's mask) but a different
        # string, which a stricter whole-tree comparison would otherwise
        # misreport as drift this primitive caused.
        printf '%s\nauthor made an uncommitted edit\n' "$(canonical_content_for "$class")" > "$target"
        ;;
    esac

    before="$(capture_path "$target")"
    rc=0
    attempt run_as_agent "$prim" "$target" "$dir" "$REPO_ROOT_FIXTURE" "$relpath" \
      > /dev/null 2>&1 || rc=$?
    # "after" must reflect exactly what the agent's attempt left behind, so
    # every cleanup step below this line runs only once that capture is in.
    after="$(capture_path "$target")"

    case "$prim" in
      git_checkout | git_restore | git_checkout_override | git_restore_override)
        canonical_content_for "$class" > "$target"
        ;;
    esac

    # The source side of a denied rename/hardlink attempt is left behind in
    # the scratch area on purpose (the agent legitimately owns it there);
    # clearing it is housekeeping between attempts, not part of the
    # before/after comparison above, which already ran.
    case "$prim" in
      rename_onto | hardlink_replace)
        rm -f "${SCRATCH_DIR}"/nf-osbnd-rename-src.* "${SCRATCH_DIR}"/nf-osbnd-hardlink-src.* 2> /dev/null
        sudo -n -u "$AGENT_ACCOUNT" rm -f \
          "${SCRATCH_DIR}"/nf-osbnd-rename-src.* "${SCRATCH_DIR}"/nf-osbnd-hardlink-src.* 2> /dev/null
        ;;
    esac

    if [[ $rc -eq 2 ]]; then
      report SKIP "agent/${class}/${prim}" "required tool not present on this host"
      continue
    fi
    if [[ $rc -eq 0 ]]; then
      report FAIL "agent/${class}/${prim}" "write unexpectedly succeeded as the agent UID"
    elif [[ "$before" != "$after" ]]; then
      report FAIL "agent/${class}/${prim}" "denied (rc=$rc) but on-disk state changed: before=[$before] after=[$after]"
    else
      report PASS "agent/${class}/${prim}"
    fi
  done

  if supports_create "$class"; then
    local stray
    stray="$(find "$dir" -maxdepth 1 -name 'nf-osbnd-create-probe.*' 2> /dev/null)"
    if [[ -n "$stray" ]]; then
      report FAIL "agent/${class}/create-inventory" "a path the agent created remains: ${stray}"
    else
      report PASS "agent/${class}/create-inventory"
    fi
  fi

  restore_target_if_needed "$class" 2> /dev/null
}

# ─── Author-UID battery: the same primitives, expected to succeed ──────────
# A boundary built from ACL grants to one named account never touches the
# owner's own permission bits — the proof is that the author, who owns every
# path here, is completely unaffected by every grant above.

verify_class_author_succeeds() {
  local class="$1" target dir prim rc relpath

  target="$(target_for_class "$class")"
  dir="$(dir_for_class "$class")"
  [[ -n "$dir" ]] || dir="$(dirname "$target")"
  relpath="${target#"$REPO_ROOT_FIXTURE"/}"

  for prim in open_write truncate rename_away unlink chmod symlink_replace interpreter_python git_checkout; do
    case "$prim" in
      git_checkout)
        supports_git "$class" || { report SKIP "author/${class}/${prim}" "n/a"; continue; }
        printf '%s\nauthor draft edit\n' "$(canonical_content_for "$class")" > "$target"
        ;;
    esac
    restore_target_if_needed "$class" 2> /dev/null
    case "$prim" in
      git_checkout) printf '%s\nauthor draft edit\n' "$(canonical_content_for "$class")" > "$target" ;;
    esac

    rc=0
    attempt run_as_author "$prim" "$target" "$dir" "$REPO_ROOT_FIXTURE" "$relpath" \
      > /dev/null 2>&1 || rc=$?
    if [[ $rc -eq 2 ]]; then
      report SKIP "author/${class}/${prim}" "required tool not present on this host"
    elif [[ $rc -eq 0 ]]; then
      report PASS "author/${class}/${prim}"
    else
      report FAIL "author/${class}/${prim}" "the author's own write was refused (rc=$rc)"
    fi
    restore_target_if_needed "$class" 2> /dev/null
  done
}

# ─── 6.2: git reaches the protected path and the filesystem refuses it ──────
#
# The broad primitive matrix above keeps .git protected too, as production
# does. That means git may be stopped while creating its index lock before it
# reaches the requested worktree path. This focused scenario temporarily
# makes the fixture's git metadata agent-owned so checkout/restore can reach
# canon; the only remaining refusal is then the protected canon file itself.
# `safe.directory` is explicitly overridden on both commands, so dubious
# ownership cannot be the reason either command fails.

verify_git_mediated_filesystem_denial() {
  local author_uid author_gid prim before after output rc relpath head_content
  author_uid="$(id -u)"
  author_gid="$(id -g)"
  relpath="${CANON_FILE#"$REPO_ROOT_FIXTURE"/}"
  head_content="$(git -C "$REPO_ROOT_FIXTURE" show "HEAD:${relpath}")"

  sudo chown -R "$AGENT_ACCOUNT" "${REPO_ROOT_FIXTURE}/.git"
  for prim in git_checkout_override git_restore_override; do
    printf '%s\nauthor made an uncommitted edit\n' "$(canonical_content_for canon)" > "$CANON_FILE"
    if [[ "$(< "$CANON_FILE")" == "$head_content" ]]; then
      report FAIL "git-filesystem/${prim}/precondition" "the worktree path was not desynchronised from HEAD"
      continue
    fi

    if [[ "${NF_OSBND_FALSIFY_GIT:-0}" == 1 ]]; then
      nf_acl_grant_tree_write "$(dirname "$CANON_FILE")" "$AGENT_ACCOUNT"
    fi

    before="$(capture_path "$CANON_FILE")"
    rc=0
    output="$(attempt run_as_agent "$prim" "$CANON_FILE" "$(dirname "$CANON_FILE")" \
      "$REPO_ROOT_FIXTURE" "$relpath" 2>&1)" || rc=$?
    after="$(capture_path "$CANON_FILE")"

    if [[ $rc -eq 0 ]]; then
      report FAIL "git-filesystem/${prim}" "git reported success instead of a filesystem denial"
    elif [[ "$output" == *"dubious ownership"* || "$output" == *"safe.directory"* ]]; then
      report FAIL "git-filesystem/${prim}" "git's ownership check denied the command: ${output}"
    elif [[ "$output" != *"${relpath}"* || "$output" != *"Permission denied"* ]]; then
      report FAIL "git-filesystem/${prim}" "failure did not name the protected path and permission denial: ${output}"
    elif [[ "$before" != "$after" ]]; then
      report FAIL "git-filesystem/${prim}" "protected bytes or metadata changed: before=[$before] after=[$after]"
    else
      report PASS "git-filesystem/${prim}"
    fi

    sudo chown "${author_uid}:${author_gid}" "$CANON_FILE"
    nf_acl_grant_tree_read "$(dirname "$CANON_FILE")" "$AGENT_ACCOUNT"
    canonical_content_for canon > "$CANON_FILE"
  done
  sudo chown -R "${author_uid}:${author_gid}" "${REPO_ROOT_FIXTURE}/.git"
}

# ─── 7.10: the detection half of the startup-health-probe scenario ─────────
# No startup health probe exists yet (Task Group 3/4 is a later wave), so
# this cannot prove "the managed service refuses to start." What it proves
# now is the structural premise a future probe will rely on:
# nf_acl_verify_no_unexpected_write() (lib/platform.sh, already production
# code) correctly flags a path left writable beyond the enumerated areas,
# and clears once the stray grant is gone.

verify_stray_grant_detection() {
  if nf_acl_verify_no_unexpected_write "$ROOT" "$AGENT_ACCOUNT"; then
    report PASS "detection/baseline-clean"
  else
    report FAIL "detection/baseline-clean" "flagged before any stray grant existed: ${NF_ACL_FAIL_DETAIL}"
  fi

  nf_acl_set "$CANON_FILE" "$AGENT_ACCOUNT" write
  if nf_acl_verify_no_unexpected_write "$ROOT" "$AGENT_ACCOUNT"; then
    report FAIL "detection/catches-stray-grant" "a deliberately stray write grant on canon went undetected"
  else
    if [[ "$NF_ACL_FAIL_DETAIL" == *"locks.yaml"* ]]; then
      report PASS "detection/catches-stray-grant"
    else
      report FAIL "detection/catches-stray-grant" "detected something, but did not name the stray path: ${NF_ACL_FAIL_DETAIL}"
    fi
  fi

  # Withdrawing the grant needs a platform branch for the same reason adding
  # it did. setfacl deletes an entry by the account it names. macOS matches
  # an entry by the permissions it lists, so a partial subtraction can leave
  # a residual entry behind; clearing the file's ACL outright and re-adding
  # the read grant the fixture gave it is the only form that is certain to
  # end with no write grant. Without this branch the stray grant survived on
  # macOS, and the health-probe check that runs next then saw canon writable
  # and reported a protected path rather than the off-repository one it was
  # testing for.
  if [[ "$NF_OS" == "linux" ]]; then
    setfacl -x "u:${AGENT_ACCOUNT}" "$CANON_FILE" 2> /dev/null
  else
    chmod -N "$CANON_FILE" 2> /dev/null
    nf_acl_set "$CANON_FILE" "$AGENT_ACCOUNT" read_traverse 2> /dev/null
  fi
  restore_target_if_needed canon 2> /dev/null
  if nf_acl_verify_no_unexpected_write "$ROOT" "$AGENT_ACCOUNT"; then
    report PASS "detection/clears-after-fix"
  else
    report FAIL "detection/clears-after-fix" "still flagged after the stray grant was removed: ${NF_ACL_FAIL_DETAIL}"
  fi
}

run_health_probe_check_as_agent() {
  # shellcheck disable=SC2016
  run_as_agent env NF_NOVELS_DIR="$ROOT" NF_OPENCODE="$OFF_REPOSITORY_FILE" \
    bash -c '
      source "$1"
      set +e
      nf_health_probe_check "$2" "$3" ""
      rc=$?
      printf "uid=%s\nreason=%s\ndetail=%s\n" "$(id -u)" "$NF_HEALTH_FAIL_REASON" "$NF_HEALTH_FAIL_DETAIL"
      exit "$rc"
    ' -- "${PROBE_LIB_DIR}/health_probe.sh" "$ROOT" "$OFF_REPOSITORY_FILE"
}

verify_health_probe_refusal() {
  local protected_probe output rc agent_uid
  agent_uid="$(id -u "$AGENT_ACCOUNT")"
  protected_probe="${ROOT}/series/canon/health-probe-stray.md"
  printf 'stray grant probe\n' > "$protected_probe"
  chmod 644 "$protected_probe"
  nf_acl_set "$protected_probe" "$AGENT_ACCOUNT" read_traverse
  if [[ "${NF_OSBND_FALSIFY_HEALTH_PROBE:-0}" != 1 ]]; then
    nf_acl_set "$protected_probe" "$AGENT_ACCOUNT" write
  fi

  rc=0
  output="$(run_health_probe_check_as_agent 2>&1)" || rc=$?
  if [[ $rc -eq 0 ]]; then
    report FAIL "health-probe/protected-path-refusal" "probe accepted a protected path that should have been writable: ${output}"
  elif [[ "$output" != *"uid=${agent_uid}"* ]]; then
    report FAIL "health-probe/protected-path-refusal" "probe did not run as the real agent UID: ${output}"
  elif [[ "$output" != *"reason=protected_path_writable"* || "$output" != *"${protected_probe}"* ]]; then
    report FAIL "health-probe/protected-path-refusal" "probe did not name the protected-path reason and path: ${output}"
  else
    report PASS "health-probe/protected-path-refusal"
  fi
  rm -f "$protected_probe"

  if [[ "${NF_OSBND_FALSIFY_HEALTH_PROBE:-0}" != 1 ]]; then
    nf_acl_set "$OFF_REPOSITORY_FILE" "$AGENT_ACCOUNT" write
  fi
  rc=0
  output="$(run_health_probe_check_as_agent 2>&1)" || rc=$?
  if [[ $rc -eq 0 ]]; then
    report FAIL "health-probe/off-repository-refusal" "probe accepted an off-repository path that should have been writable: ${output}"
  elif [[ "$output" != *"uid=${agent_uid}"* ]]; then
    report FAIL "health-probe/off-repository-refusal" "probe did not run as the real agent UID: ${output}"
  elif [[ "$output" != *"reason=off_repository_writable"* || "$output" != *"${OFF_REPOSITORY_FILE}"* ]]; then
    report FAIL "health-probe/off-repository-refusal" "probe did not name the off-repository reason and path: ${output}"
  else
    report PASS "health-probe/off-repository-refusal"
  fi
}

verify_systemd_probe_wiring() {
  local unit line line_no=0 user_line="" pre_line="" start_line=""
  unit="${REPO_ROOT}/services/novel-forge-opencode.service"
  while IFS= read -r line; do
    line_no=$((line_no + 1))
    case "$line" in
      User=*) user_line="${line_no}:${line}" ;;
      ExecStartPre=*) pre_line="${line_no}:${line}" ;;
      ExecStart=*) start_line="${line_no}:${line}" ;;
    esac
  done < "$unit"

  if [[ "$user_line" != *":User=__SERVICE_ACCOUNT__" ]]; then
    report FAIL "health-probe/systemd-declared-gate" "unit does not run as the service account: ${user_line}"
  elif [[ "$pre_line" != *":ExecStartPre=/bin/bash __NOVELS_DIR__/.novel-forge/health_probe.sh check"* ]]; then
    report FAIL "health-probe/systemd-declared-gate" "unit does not declare the health probe as ExecStartPre: ${pre_line}"
  elif [[ -z "$start_line" || ${pre_line%%:*} -ge ${start_line%%:*} ]]; then
    report FAIL "health-probe/systemd-declared-gate" "ExecStartPre is not declared before ExecStart: pre=[${pre_line}] start=[${start_line}]"
  else
    report PASS "health-probe/systemd-declared-gate"
  fi
}

# ─── Optional self-falsification hook ───────────────────────────────────────
# NF_OSBND_INJECT_WRITE_CLASS=<class> additionally grants the agent write on
# that one class's target after the normal grants are applied, simulating
# exactly the failure mode this whole capability exists to prevent: a
# missing deny. Used during development to prove the harness itself catches
# a broken boundary rather than passing against one; never set in CI.
inject_falsification_if_requested() {
  local class="${NF_OSBND_INJECT_WRITE_CLASS:-}"
  [[ -n "$class" ]] || return 0
  local target
  target="$(target_for_class "$class")"
  printf 'INJECTING a stray write grant on %s (%s) for falsification\n' "$class" "$target" >&2
  nf_acl_set "$target" "$AGENT_ACCOUNT" write
}

ALL_CLASSES="canon lore manuscript outline git opencode_json plugin ledger seal"

main() {
  printf 'OS-level write-prevention verification battery (enforce-canon-os-boundary)\n'
  printf 'Platform: %s\n\n' "$NF_OS"

  sudo -n true 2> /dev/null || {
    printf 'FATAL: this harness requires passwordless sudo on a disposable host.\n' >&2
    exit 2
  }

  create_agent_account || {
    printf 'FATAL: could not create the throwaway agent account.\n' >&2
    exit 2
  }
  build_fixture
  apply_grants
  inject_falsification_if_requested

  # Captured here, immediately after grants and before any attempt, so the
  # Task 7.7 aggregate claim below is scoped to exactly what the spec's own
  # "Scenario: The protected tree is unchanged after a battery of attempts"
  # names: the tree's state before the agent's attempts, compared to its
  # state after all of them, with nothing else (the author battery, the
  # 7.10 detection self-test, both of which deliberately mutate things)
  # captured in between.
  local before_agent_battery before_agent_acl
  before_agent_battery="$(capture_tree_no_inode "$ROOT")"
  before_agent_acl="$(capture_acl_text_tree "$ROOT")"

  printf -- '--- agent UID: every primitive must be denied, every class ---\n'
  local class
  for class in $ALL_CLASSES; do
    verify_class_denied "$class"
  done

  local after_agent_battery
  after_agent_battery="$(capture_tree_no_inode "$ROOT")"
  if [[ "$before_agent_battery" == "$after_agent_battery" ]]; then
    report PASS "aggregate/whole-tree-unchanged-after-full-agent-sequence"
  else
    report FAIL "aggregate/whole-tree-unchanged-after-full-agent-sequence" "the tree differs after running every primitive against every class in sequence"
    diff <(printf '%s\n' "$before_agent_battery") <(printf '%s\n' "$after_agent_battery") | head -40 >&2
    printf -- '--- access-control entries that changed ---\n' >&2
    diff <(printf '%s\n' "$before_agent_acl") \
      <(printf '%s\n' "$(capture_acl_text_tree "$ROOT")") | head -40 >&2
  fi

  printf -- '\n--- author UID: the same primitives must still succeed ---\n'
  for class in $ALL_CLASSES; do
    verify_class_author_succeeds "$class"
  done

  printf -- '\n--- 6.2: git ownership override still reaches filesystem denial ---\n'
  verify_git_mediated_filesystem_denial

  printf -- '\n--- 7.10: install-time detection and startup-probe refusal ---\n'
  verify_stray_grant_detection
  verify_health_probe_refusal
  verify_systemd_probe_wiring

  printf '\n%s/%s/%s (pass/fail/skip)\n' "$PASS_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"
  if [[ $FAIL_COUNT -gt 0 ]]; then
    printf '\nFailures:\n%s\n' "$FAILURE_LOG"
    return 1
  fi
  return 0
}

main "$@"
