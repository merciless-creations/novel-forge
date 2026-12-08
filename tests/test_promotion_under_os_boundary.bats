#!/usr/bin/env bats
# enforce-canon-os-boundary Task 7.9: the author-UID half of the proof
# standard this capability names — "running promotion as the author instead
# ... means the agent account's write grant never changes" (design.md) — is
# only actually proven by running a full confirmed promotion with the
# agent's read-only ACL grant in place, under a real throwaway agent account,
# and confirming the promotion still completes exactly as it does without
# that grant. tests/test_promotion.bats already proves promotion succeeds;
# this file is the one that proves the OS boundary never gets in its way,
# and that the boundary is unchanged by having run.

load 'helpers/common'

NF_PUB_TEST_ACCOUNT=""

setup() {
  nf_require_os_account_support
  nf_sandbox_setup
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  # shellcheck source=lib/lifecycle.sh
  source "${NF_REPO_ROOT}/lib/lifecycle.sh"
  # shellcheck source=lib/findings.sh
  source "${NF_REPO_ROOT}/lib/findings.sh"
  # shellcheck source=lib/ledger.sh
  source "${NF_REPO_ROOT}/lib/ledger.sh"
  # shellcheck source=lib/confirm.sh
  source "${NF_REPO_ROOT}/lib/confirm.sh"
  # shellcheck source=lib/promotion.sh
  source "${NF_REPO_ROOT}/lib/promotion.sh"

  NF_SERIES_DIR="${NF_NOVELS_DIR}/test-series"
  NF_CONFIRM_STATE_DIR="${HOME}/.local/state/novel-forge/confirmations"
  NF_PROMOTION_STATE_DIR="${HOME}/.local/state/novel-forge/promotions"
  NF_VALIDATOR_BIN="${NF_TEST_TMP}/clean-validator"
  NF_CONFIRM_NOW_EPOCH=1000
  printf '%s\n' '#!/usr/bin/env bash' 'printf '\''{"summary":{"candidates":0,"violations":0}}\\n'\''' > "$NF_VALIDATOR_BIN"
  chmod +x "$NF_VALIDATOR_BIN"
  mkdir -p "${NF_SERIES_DIR}/canon" "${NF_SERIES_DIR}/lore" \
    "${NF_SERIES_DIR}/book/manuscript" "${NF_SERIES_DIR}/.forge/staging/artefacts"
  nf_ledger_init_series "$NF_SERIES_DIR"

  git -C "$NF_SERIES_DIR" init -q
  git -C "$NF_SERIES_DIR" config user.name "Novel Forge Test"
  git -C "$NF_SERIES_DIR" config user.email "forge@example.invalid"
  printf '%s\n' "baseline" > "${NF_SERIES_DIR}/README.md"
  git -C "$NF_SERIES_DIR" add README.md .gitignore .forge/lifecycle.jsonl
  git -C "$NF_SERIES_DIR" -c commit.gpgsign=false commit -qm "baseline"

  NF_PUB_TEST_ACCOUNT="nf-test-pub-${BATS_TEST_NUMBER:-0}-$$"
  sudo useradd --system --no-create-home --shell /usr/sbin/nologin \
    "$NF_PUB_TEST_ACCOUNT" > /dev/null 2>&1
  chmod 711 "$NF_TEST_TMP"

  # The exact production grant shape: read-traverse everywhere in the
  # series, write only in .forge/staging — applied before promotion runs,
  # never after, matching how setup.sh applies it once at install time.
  nf_acl_grant_tree_read "$NF_SERIES_DIR" "$NF_PUB_TEST_ACCOUNT"
  nf_acl_grant_tree_write "${NF_SERIES_DIR}/.forge/staging" "$NF_PUB_TEST_ACCOUNT"
}

teardown() {
  sudo userdel "$NF_PUB_TEST_ACCOUNT" > /dev/null 2>&1 || true
  sudo rm -rf -- "${NF_TEST_TMP:-}" 2> /dev/null || true
  nf_sandbox_teardown
}

agent_cannot_write() {
  local path="$1"
  run sudo -n -u "$NF_PUB_TEST_ACCOUNT" bash -c ': >> "$1"' -- "$path"
  [ "$status" -ne 0 ]
}

make_artefact() {
  local identifier="$1" target="$2" body="$3"
  local artefact="${NF_SERIES_DIR}/.forge/staging/artefacts/${identifier}"

  mkdir -p "${artefact}/files"
  printf '%s\n' '---' 'status: proposed' '---' "$body" > "${artefact}/files/content.md"
  printf '%s\t%s\t%s\t%s\t\t\n' \
    "$target" "files/content.md" "proposed" "accepted" > "${artefact}/manifest.tsv"
}

@test "a confirmed promotion succeeds with the agent's read-only ACL grant already in place" {
  agent_cannot_write "${NF_SERIES_DIR}/canon/characters.md.probe"

  make_artefact "batch" "canon/characters.md" "Mira Chen is the protagonist."
  nf_promotion_validate_artifact "$NF_SERIES_DIR" "batch"
  nf_confirmation_issue "batch" "$NF_PROMOTION_ARTEFACT_HASH"
  local token="$NF_CONFIRMATION_TOKEN"

  local rc=0
  nf_promote "$NF_SERIES_DIR" "batch" "$token" || rc=$?
  [ "$rc" -eq 0 ]
  [ -f "${NF_SERIES_DIR}/canon/characters.md" ]
  grep -q '^status: accepted$' "${NF_SERIES_DIR}/canon/characters.md"
  [ -n "$NF_PROMOTION_COMMIT" ]
}

@test "the agent still cannot write the file promotion just installed into canon" {
  make_artefact "batch" "canon/characters.md" "Mira Chen is the protagonist."
  nf_promotion_validate_artifact "$NF_SERIES_DIR" "batch"
  nf_confirmation_issue "batch" "$NF_PROMOTION_ARTEFACT_HASH"
  nf_promote "$NF_SERIES_DIR" "batch" "$NF_CONFIRMATION_TOKEN"

  agent_cannot_write "${NF_SERIES_DIR}/canon/characters.md"
}
