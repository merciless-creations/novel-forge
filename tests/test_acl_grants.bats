#!/usr/bin/env bats
# Exercises lib/platform.sh's ACL grant wrappers against a real throwaway OS
# account and real POSIX ACLs — the proof standard canon-write-prevention
# requires for anything claiming to grant or deny access: a real operation
# under a real UID, inspected afterward, not a call to an internal predicate.
# Every account name is test-unique and distinctly prefixed so a failure
# never collides with, or could ever be mistaken for, the production
# novel-forge-agent account. teardown() removes it unconditionally so a
# failing test still leaves the host clean.

load 'helpers/common'

NF_ACL_TEST_ACCOUNT=""

setup() {
  nf_require_os_account_support
  nf_sandbox_setup
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"

  NF_ACL_TEST_ACCOUNT="nf-test-acl-${BATS_TEST_NUMBER:-0}-$$"
  nf_os_account_create "$NF_ACL_TEST_ACCOUNT"

  # mktemp -d leaves the sandbox root at mode 700, which would otherwise
  # block every real-UID check below regardless of what this file grants
  # further down — an outer-sandbox artefact, not something any test here
  # means to exercise. Traverse-only, same as any other ancestor grant.
  # The runner's temporary root sits under directories this throwaway
  # account cannot traverse, which fails every check below before any ACL
  # under test is consulted. /tmp happens to be world-traversable on a
  # developer machine, which is why this only ever showed up in CI.
  #
  # nf_acl_grant_ancestors_traverse, not nf_test_open_ancestors: the latter
  # only ever sets the "other" mode bit, which a directory the OS itself
  # manages (macOS's per-user /var/folders/<xx>/<hash> temp root) need not
  # honour the same way a plain mkdir'd directory does, and it swallows a
  # refused chmod with `|| true` so a host where that bit never takes would
  # fail every test below with no hint why. A named-account ACL entry is the
  # same mechanism this file's own write/read grants are proven by, on
  # exactly this macOS temp-root shape, by "traverse-only ancestor grants
  # let the account reach a leaf through otherwise closed directories"
  # below and by tests/verify-os-write-prevention.sh's identical call.
  nf_acl_grant_ancestors_traverse "$NF_TEST_TMP" "$NF_ACL_TEST_ACCOUNT" "/"
  chmod 711 "$NF_TEST_TMP"

  NF_WORK="${NF_TEST_TMP}/work"
  mkdir -p "$NF_WORK"
  chmod 711 "$NF_WORK"

  # Every test below creates its own content under a restrictive umask so a
  # plain "other" permission bit never accidentally grants the throwaway
  # account access that only a named ACL entry is supposed to provide:
  # without this, this host's ordinary 002 umask would leave a freshly
  # created file world-readable regardless of any ACL this file grants,
  # which would make a passing assertion prove nothing about the ACL
  # mechanism under test. $NF_WORK itself stays traversable (chmod above)
  # so this restriction only reaches content created after this line.
  umask 077
}

teardown() {
  nf_os_account_remove "$NF_ACL_TEST_ACCOUNT"
  # A few tests have the throwaway account create its own subdirectory
  # inside a granted write area; that subdirectory's owner is the account,
  # not the invoking test user, so a plain rm -rf cannot remove it once the
  # account above is gone. sudo first, then the shared teardown finds
  # nothing left to remove.
  sudo rm -rf -- "${NF_TEST_TMP:-}" 2> /dev/null || true
  nf_sandbox_teardown
}

account_can() {
  local flag="$1" path="$2" probe=0
  nf_acl_account_can "$NF_ACL_TEST_ACCOUNT" "$flag" "$path" || probe=$?
  if [[ $probe -eq 2 ]]; then
    echo "probe could not run as ${NF_ACL_TEST_ACCOUNT}: ${NF_ACL_PROBE_DETAIL}" >&2
    return 1
  fi
  return "$probe"
}

# A bare `! account_can ...` line is invisible to bats' errexit-based failure
# detection: bash explicitly exempts a `!`-negated command from triggering
# `set -e`, so a failing negation would silently let the test keep running
# and report ok regardless of what the negated check actually found (the
# exact mistake tests/test_metadata_baseline.bats's own helper already
# avoids for the identical reason). Every "the account must not be able to
# do this" assertion in this file goes through `run` and an explicit status
# check instead.
account_cannot() {
  local flag="$1" path="$2"
  run nf_acl_account_can "$NF_ACL_TEST_ACCOUNT" "$flag" "$path"
  # Status 2 means the question was never asked. Accepting it here would let
  # every "the account must not be able to" assertion in this file pass on a
  # host where the probe is broken, proving nothing about any ACL.
  [ "$status" -eq 1 ] || {
    echo "expected a denial, got status ${status}: ${output}" >&2
    return 1
  }
}

# ─── Filesystem capability detection (Task 2.5) ─────────────────────────────

@test "a real ACL-capable filesystem reports capable" {
  nf_acl_filesystem_capable "$NF_WORK"
}

@test "a host missing setfacl/getfacl reports incapable rather than capable" {
  # nf_acl_filesystem_capable's macOS branch never checks for a named tool;
  # it runs chmod +a directly and trusts the exit status. chmod itself is a
  # core system utility that cannot be "missing" the way setfacl/getfacl can
  # be on Linux, so there is no way to construct a macOS host where this
  # probe would read as incapable for the reason this test exercises.
  if [[ "$NF_OS" == "macos" ]]; then
    skip "macOS's ACL capability check has no separate tool to go missing; it probes chmod +a directly, and chmod is always present"
  fi
  local fake_bin="${NF_TEST_TMP}/no-acl-bin"
  local tool src
  mkdir -p "$fake_bin"
  for tool in bash id stat find chmod rm; do
    src="$(command -v "$tool")" || continue
    ln -sf "$src" "${fake_bin}/${tool}"
  done

  run env PATH="$fake_bin" bash -c '
    source "'"${NF_REPO_ROOT}"'/lib/platform.sh" > /dev/null
    nf_acl_filesystem_capable "'"${NF_WORK}"'"
  '
  [ "$status" -ne 0 ]
}

# ─── Ancestor chain (shared by setup.sh's metadata capture and the ACL grant) ─

@test "nf_path_ancestors walks from the target's parent up to and including stop_at" {
  mkdir -p "${NF_WORK}/a/b/c"
  local expected
  expected="$(printf '%s\n%s\n%s\n%s' \
    "${NF_WORK}/a/b/c" "${NF_WORK}/a/b" "${NF_WORK}/a" "$NF_WORK")"

  [ "$(nf_path_ancestors "${NF_WORK}/a/b/c/leaf.md" "$NF_WORK")" = "$expected" ]
}

# ─── Repository-wide read grant (Task 2.1) ──────────────────────────────────

@test "the read-traverse tree grant lets the account read a file but never write it" {
  local dir="${NF_WORK}/canon"
  mkdir -p "$dir"
  printf 'lore' > "${dir}/characters.md"

  nf_acl_grant_tree_read "$dir" "$NF_ACL_TEST_ACCOUNT"

  account_can r "${dir}/characters.md"
  account_cannot w "${dir}/characters.md"
}

@test "the read-traverse grant's default ACL covers a file created after the grant (Task 2.3)" {
  local dir="${NF_WORK}/canon"
  mkdir -p "$dir"
  nf_acl_grant_tree_read "$dir" "$NF_ACL_TEST_ACCOUNT"

  printf 'new chapter' > "${dir}/chapter-02.md"

  account_can r "${dir}/chapter-02.md"
}

@test "the read grant survives the author's restrictive umask" {
  local dir="${NF_WORK}/canon"
  mkdir -p "$dir"
  nf_acl_grant_tree_read "$dir" "$NF_ACL_TEST_ACCOUNT"

  # A directory carrying a default ACL has the author's umask bypassed
  # entirely for files created inside it (umask(2); design.md's ACL
  # decision quotes this as the actual, provable reason ACLs survive this
  # case and a dedicated-group-plus-plain-mode scheme would not).
  (umask 077 && printf 'restrictive' > "${dir}/chapter-restrictive.md")

  account_can r "${dir}/chapter-restrictive.md"
}

# ─── Write-area grant (Tasks 2.2, 2.3, 2.7) ─────────────────────────────────

@test "the write tree grant lets the account create and write files" {
  local dir="${NF_WORK}/staging"
  mkdir -p "$dir"
  nf_acl_grant_tree_write "$dir" "$NF_ACL_TEST_ACCOUNT"

  sudo -n -u "$NF_ACL_TEST_ACCOUNT" bash -c "printf staged > '${dir}/job.md'"

  # Read back through the same account: the file the account just created
  # under its own umask may carry no "other" bit at all, so confirming its
  # content is itself a real-UID operation, not a plain `cat` as the author.
  [ "$(sudo -n -u "$NF_ACL_TEST_ACCOUNT" cat "${dir}/job.md")" = "staged" ]
}

@test "the write grant's default ACL covers a subdirectory created after the grant" {
  local dir="${NF_WORK}/staging"
  mkdir -p "$dir"
  nf_acl_grant_tree_write "$dir" "$NF_ACL_TEST_ACCOUNT"

  sudo -n -u "$NF_ACL_TEST_ACCOUNT" mkdir "${dir}/imports"
  sudo -n -u "$NF_ACL_TEST_ACCOUNT" bash -c "printf report > '${dir}/imports/report.md'"

  sudo -n -u "$NF_ACL_TEST_ACCOUNT" test -f "${dir}/imports/report.md"
}

@test "the write grant does not make an ordinary file executable" {
  local dir="${NF_WORK}/staging"
  mkdir -p "$dir"
  printf 'plain' > "${dir}/plain.md"
  nf_acl_grant_tree_write "$dir" "$NF_ACL_TEST_ACCOUNT"

  account_cannot x "${dir}/plain.md"
}

# ─── Symlink safety: the walk never dereferences (hard requirement) ─────────
# An agent that legitimately owns its staging area can plant a symlink
# inside it. A recursive ACL command that followed that link would hand the
# agent a way to aim a privileged, author-run operation at any path on the
# machine. These prove the walk-grant cannot be redirected that way for
# either a file symlink or a directory symlink.

@test "a file symlink planted in a writable tree is never dereferenced by the grant" {
  local staging="${NF_WORK}/staging"
  local outside="${NF_TEST_TMP}/outside"
  mkdir -p "$staging" "$outside"
  printf 'root-owned secret' > "${outside}/secret.txt"
  chmod 600 "${outside}/secret.txt"
  ln -s "${outside}/secret.txt" "${staging}/escape"

  nf_acl_grant_tree_write "$staging" "$NF_ACL_TEST_ACCOUNT"

  run nf_acl_text "${outside}/secret.txt"
  [[ "$output" != *"$NF_ACL_TEST_ACCOUNT"* ]]
  account_cannot r "${outside}/secret.txt"
  account_cannot w "${outside}/secret.txt"
  [ "$(nf_file_mode "${outside}/secret.txt")" = "600" ]
}

@test "a directory symlink planted in a writable tree is not descended into by the grant" {
  local staging="${NF_WORK}/staging2"
  local outside="${NF_TEST_TMP}/outside-dir"
  mkdir -p "$staging" "${outside}/nested"
  printf 'deep secret' > "${outside}/nested/deep.md"
  chmod 600 "${outside}/nested/deep.md"
  ln -s "$outside" "${staging}/escape-dir"

  chmod 700 "$outside"
  nf_acl_grant_tree_write "$staging" "$NF_ACL_TEST_ACCOUNT"

  # Nothing descends into the target's contents...
  run nf_acl_text "${outside}/nested/deep.md"
  [[ "$output" != *"$NF_ACL_TEST_ACCOUNT"* ]]
  account_cannot r "${outside}/nested/deep.md"

  # ...and the target directory itself gains no entry either: a symlink
  # encountered as a leaf, not only one `find` would have to traverse
  # through, must never be handed to setfacl/chmod +a at all.
  run nf_acl_text "$outside"
  [[ "$output" != *"$NF_ACL_TEST_ACCOUNT"* ]]
  account_cannot x "$outside"
}

# ─── Traverse-only ancestor grants (Task 2.14) ──────────────────────────────

@test "a leaf grant alone is useless behind closed ancestor directories" {
  local c="${NF_WORK}/a/b/c"
  mkdir -p "$c"
  chmod 700 "${NF_WORK}/a" "${NF_WORK}/a/b" "$c"
  printf 'deep content' > "${c}/leaf.md"
  nf_acl_set "${c}/leaf.md" "$NF_ACL_TEST_ACCOUNT" read_traverse

  account_cannot r "${c}/leaf.md"
}

@test "traverse-only ancestor grants let the account reach a leaf through otherwise closed directories" {
  local c="${NF_WORK}/a/b/c"
  mkdir -p "$c"
  chmod 700 "${NF_WORK}/a" "${NF_WORK}/a/b" "$c"
  printf 'deep content' > "${c}/leaf.md"
  nf_acl_set "${c}/leaf.md" "$NF_ACL_TEST_ACCOUNT" read_traverse

  nf_acl_grant_ancestors_traverse "${c}/leaf.md" "$NF_ACL_TEST_ACCOUNT" "$NF_WORK"

  account_can r "${c}/leaf.md"
}

@test "an ancestor traverse grant confers traverse only, never read or write on the ancestor itself" {
  local c="${NF_WORK}/a/b/c"
  mkdir -p "$c"
  chmod 700 "${NF_WORK}/a"
  nf_acl_grant_ancestors_traverse "${c}/leaf.md" "$NF_ACL_TEST_ACCOUNT" "$NF_WORK"

  account_can x "${NF_WORK}/a"
  account_cannot r "${NF_WORK}/a"
  account_cannot w "${NF_WORK}/a"
}

# ─── Leaf grants (OpenCode binary, processed.json, macOS env file) ──────────

@test "a leaf read-execute grant lets the account execute a single file" {
  local bin="${NF_WORK}/opencode"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$bin"
  chmod 700 "$bin"

  nf_acl_grant_binary_read_execute "$bin" "$NF_ACL_TEST_ACCOUNT"

  account_can r "$bin"
  account_can x "$bin"
  account_cannot w "$bin"
}

@test "a leaf read-write grant lets the account close its own job file" {
  local job="${NF_WORK}/ready/job-1"
  mkdir -p "$job"
  chmod 711 "${NF_WORK}/ready" "$job"
  local record="${job}/processed.json"
  : > "$record"
  chmod 600 "$record"

  nf_acl_grant_file_read_write "$record" "$NF_ACL_TEST_ACCOUNT"

  account_can r "$record"
  account_can w "$record"
  sudo -n -u "$NF_ACL_TEST_ACCOUNT" \
    bash -c "printf '{\"job\":\"job-1\"}' > '$record'"
  [ "$(cat "$record")" = '{"job":"job-1"}' ]
}

@test "the job-file grant confers no create or write right on the job directory" {
  local job="${NF_WORK}/ready/job-2"
  mkdir -p "$job"
  chmod 711 "${NF_WORK}/ready"
  chmod 700 "$job"
  local record="${job}/processed.json"
  : > "$record"

  nf_acl_grant_file_read_write "$record" "$NF_ACL_TEST_ACCOUNT"

  account_cannot w "$job"
  run sudo -n -u "$NF_ACL_TEST_ACCOUNT" touch "${job}/smuggled.md"
  [ "$status" -ne 0 ]
  [ ! -e "${job}/smuggled.md" ]
}

@test "a leaf grant refuses a symlink target" {
  local real="${NF_WORK}/real-binary"
  local link="${NF_WORK}/opencode"
  touch "$real"
  chmod 700 "$real"
  ln -s "$real" "$link"

  local rc=0
  nf_acl_grant_binary_read_execute "$link" "$NF_ACL_TEST_ACCOUNT" || rc=$?
  [ "$rc" -ne 0 ]
  [ "$NF_ACL_FAIL_REASON" = "path_missing" ]
}

@test "a leaf grant refuses a path that does not exist" {
  local rc=0
  nf_acl_grant_binary_read_execute "${NF_WORK}/never-created" "$NF_ACL_TEST_ACCOUNT" || rc=$?
  [ "$rc" -ne 0 ]
  [ "$NF_ACL_FAIL_REASON" = "path_missing" ]
}

# ─── Post-grant verification sweep (Tasks 2.17-2.18) ────────────────────────

@test "the no-unexpected-write sweep passes when only the enumerated areas are writable" {
  local novels="${NF_WORK}/novels"
  mkdir -p "${novels}/myseries/.forge/staging" "${novels}/myseries/canon" \
    "${novels}/.forge/received"
  touch "${novels}/myseries/canon/locks.yaml"

  nf_acl_grant_tree_read "$novels" "$NF_ACL_TEST_ACCOUNT"
  nf_acl_grant_tree_write "${novels}/myseries/.forge/staging" "$NF_ACL_TEST_ACCOUNT"
  nf_acl_grant_tree_write "${novels}/.forge/received" "$NF_ACL_TEST_ACCOUNT"

  nf_acl_verify_no_unexpected_write "$novels" "$NF_ACL_TEST_ACCOUNT"
}

@test "the no-unexpected-write sweep fails closed and names the path when canon is writable" {
  local novels="${NF_WORK}/novels2"
  mkdir -p "${novels}/myseries/canon"
  touch "${novels}/myseries/canon/locks.yaml"

  # The ordinary repository-wide grant first, so the account can reach the
  # file at all; without this the account could not even traverse down to
  # it, and the sweep below would trivially report nothing writable for the
  # wrong reason (unreachable, not correctly denied).
  nf_acl_grant_tree_read "$novels" "$NF_ACL_TEST_ACCOUNT"
  # Simulates a mis-grant on top of that: write access where only read
  # should ever exist.
  nf_acl_set "${novels}/myseries/canon/locks.yaml" "$NF_ACL_TEST_ACCOUNT" write

  local rc=0
  nf_acl_verify_no_unexpected_write "$novels" "$NF_ACL_TEST_ACCOUNT" || rc=$?
  [ "$rc" -ne 0 ]
  [ "$NF_ACL_FAIL_REASON" = "writable_beyond_enumerated" ]
  [[ "$NF_ACL_FAIL_DETAIL" == *"locks.yaml"* ]]
}

@test "the no-unexpected-write sweep does not flag the pre-created processed.json exception" {
  local novels="${NF_WORK}/novels3"
  mkdir -p "${novels}/.inbox/ready/job-1"
  : > "${novels}/.inbox/ready/job-1/processed.json"
  # The per-file grant this exception describes (Task 2.8) is provisioned by
  # the watcher at publish time in a later wave; nf_acl_set is the same
  # underlying primitive that grant will use, applied directly here so this
  # test can exercise the verification sweep's exception on its own.
  nf_acl_set "${novels}/.inbox/ready/job-1/processed.json" "$NF_ACL_TEST_ACCOUNT" write

  nf_acl_verify_no_unexpected_write "$novels" "$NF_ACL_TEST_ACCOUNT"
}

# ─── The structural reason a probe can verify but never repair (Task 4.5) ───

@test "the grantee account cannot alter the ACL entry that grants it; only the owner can" {
  local dir="${NF_WORK}/protected"
  mkdir -p "$dir"
  nf_acl_grant_tree_write "$dir" "$NF_ACL_TEST_ACCOUNT"
  account_can w "$dir"

  # A health probe running as this same grantee account could never repair
  # this grant even if it were specified to: altering an ACL entry requires
  # the path's owner or root, never merely a name already in an entry on
  # that path (design.md's ACL-normaliser decision). This is why
  # canon-write-prevention's Task 4.5 attributes every reapplication to the
  # author-owned watcher normaliser and never to the agent-UID probe.
  #
  # Linux's setfacl -x only needs the principal; macOS's chmod -a must
  # repeat the exact ACE string chmod +a used to add it, so this resolves
  # that string through nf_acl_ace_string_macos (lib/platform.sh) — the
  # single source of truth nf_acl_set_macos itself uses — rather than
  # re-deriving the mode-to-ACE mapping by hand.
  if [[ "$NF_OS" == "linux" ]]; then
    run sudo -n -u "$NF_ACL_TEST_ACCOUNT" setfacl -x "u:${NF_ACL_TEST_ACCOUNT}" "$dir"
  else
    local perm
    perm="$(nf_acl_ace_string_macos write dir)"
    run sudo -n -u "$NF_ACL_TEST_ACCOUNT" chmod -a "${NF_ACL_TEST_ACCOUNT} allow ${perm}" "$dir"
  fi
  [ "$status" -ne 0 ]
  account_can w "$dir"

  # The owner — the identity the watcher normaliser actually runs as —
  # removes the same entry without issue.
  if [[ "$NF_OS" == "linux" ]]; then
    setfacl -x "u:${NF_ACL_TEST_ACCOUNT}" "$dir"
  else
    chmod -a "${NF_ACL_TEST_ACCOUNT} allow ${perm}" "$dir"
  fi
  account_cannot w "$dir"
}
