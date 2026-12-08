#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  NF_ARTIFACT="${NF_TEST_TMP}/validator-artifact"
  NF_INSTALLED_VALIDATOR="${HOME}/.local/bin/novel-forge-validator"
}

teardown() {
  nf_sandbox_teardown
}

nf_pinned_validator_version() {
  awk -F= '$1 == "NF_VALIDATOR_VERSION" { print $2 }' "${NF_REPO_ROOT}/pins.env"
}

nf_sha256_hex() {
  python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"
}

write_installable_validator() {
  cat > "$NF_ARTIFACT" <<STUB
#!/usr/bin/env bash
if [[ "\${1:-}" == --version ]]; then
  echo "novel-forge-validator $(nf_pinned_validator_version) (rule-table 1)"
  exit 0
fi
cat <<'JSON'
{"findings":[
{"rule":"prose.sentence-opener","path":"book-one/manuscript/chapter-02-catalogued.md","matched_text":"Mara","location":{"start":{"line":11}}},
{"rule":"prose.adverb","path":"book-one/manuscript/chapter-02-catalogued.md","matched_text":"slowly","location":{"start":{"line":11}}},
{"rule":"prose.passive","path":"book-one/manuscript/chapter-02-catalogued.md","matched_text":"was written","location":{"start":{"line":11}}},
{"rule":"prose.conjunction-opener","path":"book-one/manuscript/chapter-02-catalogued.md","matched_text":"But","location":{"start":{"line":12}}},
{"rule":"canon.spelling","path":"book-one/manuscript/chapter-02-catalogued.md","matched_text":"SKYFIRE","location":{"start":{"line":13}}}
]}
JSON
exit 1
STUB
  chmod +x "$NF_ARTIFACT"
}

run_validator_install() {
  local checksum="$1"

  run env HOME="$HOME" NF_TEST_SETUP="$NF_SETUP" NF_TEST_ARTIFACT="$NF_ARTIFACT" \
    NF_TEST_CHECKSUM="$checksum" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      NF_VALIDATOR_ARTIFACT_FILE="$NF_TEST_ARTIFACT"
      case "$(nf_validator_target)" in
        darwin-amd64) NF_VALIDATOR_SHA256_DARWIN_AMD64="$NF_TEST_CHECKSUM" ;;
        darwin-arm64) NF_VALIDATOR_SHA256_DARWIN_ARM64="$NF_TEST_CHECKSUM" ;;
        linux-amd64) NF_VALIDATOR_SHA256_LINUX_AMD64="$NF_TEST_CHECKSUM" ;;
        linux-arm64) NF_VALIDATOR_SHA256_LINUX_ARM64="$NF_TEST_CHECKSUM" ;;
        *) exit 1 ;;
      esac
      install_validator
    '
}

load_promotion_gate() {
  # shellcheck source=lib/platform.sh
  source "${NF_REPO_ROOT}/lib/platform.sh"
  # shellcheck source=lib/lifecycle.sh
  source "${NF_REPO_ROOT}/lib/lifecycle.sh"
  # shellcheck source=lib/ledger.sh
  source "${NF_REPO_ROOT}/lib/ledger.sh"
  # shellcheck source=lib/promotion.sh
  source "${NF_REPO_ROOT}/lib/promotion.sh"

  NF_SERIES_DIR="${NF_TEST_TMP}/series"
  mkdir -p "${NF_SERIES_DIR}/book/manuscript"
  printf '%s\n' 'series:' '  name: "Gate"' > "${NF_SERIES_DIR}/SERIES.yaml"

  NF_TRANSACTION="${NF_TEST_TMP}/transaction"
  mkdir -p "${NF_TRANSACTION}/new/book/manuscript"
  printf '%s\n' '---' 'status: accepted' '---' 'Text.' \
    > "${NF_TRANSACTION}/new/book/manuscript/chapter-01-text.md"
  printf '%s|%s|%s|%s|%s\n' \
    'book/manuscript/chapter-01-text.md' proposed accepted '' '' \
    > "${NF_TRANSACTION}/work.tsv"
}

build_real_validator() {
  NF_VALIDATOR_BIN="${NF_TEST_TMP}/novel-forge-validator"
  ( cd "${NF_REPO_ROOT}/validator" &&
      GOFLAGS=-mod=mod GOPROXY=off go build -o "$NF_VALIDATOR_BIN" ./cmd/... ) || return 1
  [ -x "$NF_VALIDATOR_BIN" ]
}

stage_real_series() {
  NF_SERIES_DIR="${NF_TEST_TMP}/real-series"
  cp -R "${NF_REPO_ROOT}/validator/testdata/golden-series" "$NF_SERIES_DIR"

  NF_TRANSACTION="${NF_TEST_TMP}/real-transaction"
  mkdir -p "${NF_TRANSACTION}/new/book-one/manuscript"
  printf '%s|%s|%s|%s|%s\n' \
    'book-one/manuscript/chapter-03-staged.md' proposed accepted '' '' \
    > "${NF_TRANSACTION}/work.tsv"
}

@test "setup installs a checksummed validator and verifies version plus golden corpus" {
  write_installable_validator
  local checksum
  checksum="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$NF_ARTIFACT")"

  run_validator_install "$checksum"

  [ "$status" -eq 0 ]
  [ -x "$NF_INSTALLED_VALIDATOR" ]
  [[ "$output" == *"verified against the golden corpus"* ]]
}

@test "setup refuses a validator artefact whose checksum differs from the pin" {
  write_installable_validator

  run_validator_install "0000000000000000000000000000000000000000000000000000000000000000"

  [ "$status" -ne 0 ]
  [ ! -e "$NF_INSTALLED_VALIDATOR" ]
  [[ "$output" == *"checksum mismatch"* ]]
}

@test "promotion permits candidate-only validator output and retains its report" {
  load_promotion_gate
  NF_VALIDATOR_BIN="${NF_TEST_TMP}/candidate-validator"
  printf '%s\n' '#!/usr/bin/env bash' 'echo '\''{"summary":{"candidates":1,"violations":0}}'\''' 'exit 3' \
    > "$NF_VALIDATOR_BIN"
  chmod +x "$NF_VALIDATOR_BIN"

  run nf_promotion_validate_staged "$NF_SERIES_DIR" "$NF_TRANSACTION"

  [ "$status" -eq 0 ]
  [ -f "${NF_TRANSACTION}/validator-book_manuscript_chapter-01-text.md.json" ]
}

@test "promotion refuses invariant violations and reports the staged validator output" {
  load_promotion_gate
  NF_VALIDATOR_BIN="${NF_TEST_TMP}/violating-validator"
  printf '%s\n' '#!/usr/bin/env bash' 'echo '\''{"summary":{"candidates":0,"violations":1}}'\''' 'exit 1' \
    > "$NF_VALIDATOR_BIN"
  chmod +x "$NF_VALIDATOR_BIN"

  if nf_promotion_validate_staged "$NF_SERIES_DIR" "$NF_TRANSACTION"; then
    false
  fi

  [ "$NF_PROMOTION_FAIL_REASON" = validator_violation ]
  [[ "$NF_PROMOTION_FAIL_DETAIL" == *"promotion refused"* ]]
  [ -f "$NF_PROMOTION_VALIDATION_REPORT" ]
}

@test "promotion refuses an explicit request to skip validation" {
  load_promotion_gate

  if nf_promote "$NF_SERIES_DIR" missing fabricated --skip-validation; then
    false
  fi
  [ "$NF_PROMOTION_FAIL_REASON" = validation_required ]
  [ ! -e "${NF_SERIES_DIR}/.forge/promotion.lock" ]
}

@test "the real validator permits a clean staged chapter through the gate" {
  load_promotion_gate
  build_real_validator
  stage_real_series
  printf '%s\n' '---' 'title: "Chapter 3: Staged"' 'chapter: 3' 'story: "Embers"' \
    'series: "Golden Ash"' 'part: "Part One"' 'pov: "Mara Vale"' 'word_count: 4' \
    'status: "imported"' '---' 'Rain hammered the roof.' \
    > "${NF_TRANSACTION}/new/book-one/manuscript/chapter-03-staged.md"

  run nf_promotion_validate_staged "$NF_SERIES_DIR" "$NF_TRANSACTION"

  [ "$status" -eq 0 ]
  [ -z "$NF_PROMOTION_FAIL_REASON" ]
}

@test "the real validator refuses a staged chapter whose number contradicts its filename" {
  load_promotion_gate
  build_real_validator
  stage_real_series
  printf '%s\n' '---' 'title: "Chapter 3: Staged"' 'chapter: 9' 'story: "Embers"' \
    'series: "Golden Ash"' 'part: "Part One"' 'pov: "Mara Vale"' 'word_count: 4' \
    'status: "imported"' '---' 'Rain hammered the roof.' \
    > "${NF_TRANSACTION}/new/book-one/manuscript/chapter-03-staged.md"

  if nf_promotion_validate_staged "$NF_SERIES_DIR" "$NF_TRANSACTION"; then
    echo "promotion gate accepted a chapter whose number contradicts its filename"
    false
  fi

  [ "$NF_PROMOTION_FAIL_REASON" = validator_violation ]
  grep -q '"rule":"chapter.number"' "$NF_PROMOTION_VALIDATION_REPORT"
}

@test "the gate validates the proposed tree so sibling chapters are visible" {
  load_promotion_gate
  build_real_validator
  stage_real_series
  printf '%s\n' '---' 'title: "Chapter 3: Staged"' 'chapter: 3' 'story: "Embers"' \
    'series: "Golden Ash"' 'part: "Part One"' 'pov: "Mara Vale"' 'word_count: 4' \
    'status: "imported"' '---' 'Rain hammered the roof.' \
    > "${NF_TRANSACTION}/new/book-one/manuscript/chapter-03-staged.md"

  nf_promotion_validate_staged "$NF_SERIES_DIR" "$NF_TRANSACTION"

  [ -f "${NF_TRANSACTION}/validate/SERIES.yaml" ]
  [ -f "${NF_TRANSACTION}/validate/book-one/manuscript/chapter-01-clean.md" ]
  [ -f "${NF_TRANSACTION}/validate/book-one/manuscript/chapter-03-staged.md" ]
  [ ! -e "${NF_TRANSACTION}/validate/.forge" ]
}

run_refresh_validator() {
  local checksum="$1"

  run env HOME="$HOME" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="$NF_SETUP" NF_TEST_ARTIFACT="$NF_ARTIFACT" \
    NF_TEST_CHECKSUM="$checksum" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      NF_VALIDATOR_ARTIFACT_FILE="$NF_TEST_ARTIFACT"
      case "$(nf_validator_target)" in
        darwin-amd64) NF_VALIDATOR_SHA256_DARWIN_AMD64="$NF_TEST_CHECKSUM" ;;
        darwin-arm64) NF_VALIDATOR_SHA256_DARWIN_ARM64="$NF_TEST_CHECKSUM" ;;
        linux-amd64) NF_VALIDATOR_SHA256_LINUX_AMD64="$NF_TEST_CHECKSUM" ;;
        linux-arm64) NF_VALIDATOR_SHA256_LINUX_ARM64="$NF_TEST_CHECKSUM" ;;
        *) exit 1 ;;
      esac
      refresh_pinned_validator
    '
}

install_validator_reporting() {
  mkdir -p "$(dirname "$NF_INSTALLED_VALIDATOR")"
  cat > "$NF_INSTALLED_VALIDATOR" <<STUB
#!/usr/bin/env bash
echo "novel-forge-validator $1 (rule-table 1)"
exit 0
STUB
  chmod +x "$NF_INSTALLED_VALIDATOR"
}

@test "an upgrade installs the pinned validator when none is present" {
  write_installable_validator
  local checksum
  checksum="$(nf_sha256_hex "$NF_ARTIFACT")"

  run_refresh_validator "$checksum"

  [ "$status" -eq 0 ]
  [[ "$output" == *"Installing the pinned manuscript validator"* ]]
  [ "$("$NF_INSTALLED_VALIDATOR" --version)" = "novel-forge-validator $(nf_pinned_validator_version) (rule-table 1)" ]
  grep -q "^pin_validator=$(nf_pinned_validator_version)$" "$NF_INSTALL_MARKER"
}

@test "an upgrade replaces a validator left behind at an older version" {
  install_validator_reporting 0.1.0
  write_installable_validator
  local checksum
  checksum="$(nf_sha256_hex "$NF_ARTIFACT")"

  run_refresh_validator "$checksum"

  [ "$status" -eq 0 ]
  [[ "$output" == *"Replacing manuscript validator 0.1.0"* ]]
  [ "$("$NF_INSTALLED_VALIDATOR" --version)" = "novel-forge-validator $(nf_pinned_validator_version) (rule-table 1)" ]
  grep -q "^pin_validator=$(nf_pinned_validator_version)$" "$NF_INSTALL_MARKER"
}

@test "an upgrade leaves a validator already at the pinned version untouched" {
  install_validator_reporting "$(nf_pinned_validator_version)"
  local before
  before="$(nf_sha256_hex "$NF_INSTALLED_VALIDATOR")"
  write_installable_validator

  run_refresh_validator "deliberately-wrong-checksum"

  [ "$status" -eq 0 ]
  [[ "$output" != *"Replacing manuscript validator"* ]]
  [[ "$output" != *"Installing the pinned manuscript validator"* ]]
  [ "$(nf_sha256_hex "$NF_INSTALLED_VALIDATOR")" = "$before" ]
}
