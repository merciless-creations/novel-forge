#!/usr/bin/env bash

nf_canon_verification_setup() {
  NF_SERIES_DIR="${NF_NOVELS_DIR}/verification-sea"
  NF_CONFIRM_STATE_DIR="${HOME}/.local/state/novel-forge/confirmations"
  NF_PROMOTION_STATE_DIR="${HOME}/.local/state/novel-forge/promotions"
  NF_CONFIRM_NOW_EPOCH=1000
  export NF_SERIES_DIR NF_CONFIRM_STATE_DIR NF_PROMOTION_STATE_DIR NF_CONFIRM_NOW_EPOCH

  mkdir -p "$NF_NOVELS_DIR"
  cp -R "${NF_REPO_ROOT}/tests/fixtures/canon-series" "$NF_SERIES_DIR"
  mkdir -p "${NF_SERIES_DIR}/.forge/staging/artefacts"
  nf_ledger_init_series "$NF_SERIES_DIR"

  NF_VALIDATOR_BIN="${NF_TEST_TMP}/clean-validator"
  export NF_VALIDATOR_BIN
  printf '%s\n' '#!/usr/bin/env bash' \
    'printf '\''{"summary":{"candidates":0,"violations":0}}\\n'\''' > "$NF_VALIDATOR_BIN"
  chmod +x "$NF_VALIDATOR_BIN"

  git -C "$NF_SERIES_DIR" init -q
  git -C "$NF_SERIES_DIR" config user.name "Novel Forge Verification"
  git -C "$NF_SERIES_DIR" config user.email "verification@example.invalid"
  git -C "$NF_SERIES_DIR" config commit.gpgsign false
  git -C "$NF_SERIES_DIR" add .
  git -C "$NF_SERIES_DIR" commit -qm "golden fixture"
}

nf_fixture_status() {
  awk '
    NR == 1 && $0 == "---" { front = 1; next }
    front && $0 == "---" { exit }
    front && /^status:[[:space:]]*/ {
      sub(/^status:[[:space:]]*/, "")
      print
      exit
    }
  ' "$1"
}

nf_assert_fixture_transition_matrix() {
  local source target transition seen_states=""
  local document

  while IFS= read -r document; do
    source="$(nf_fixture_status "$document")"
    case " $seen_states " in
      *" $source "*) ;;
      *) seen_states="${seen_states}${seen_states:+ }${source}" ;;
    esac
  done < <(find "$NF_SERIES_DIR" -type f -name '*.md' -print)

  for source in $NF_DOCUMENT_STATES; do
    [[ " $seen_states " == *" $source "* ]] || return 1
    for target in $NF_DOCUMENT_STATES; do
      transition="${source}:${target}"
      case " $NF_LEGAL_TRANSITIONS " in
        *" $transition "*) nf_lifecycle_transition_allowed "$source" "$target" || return 1 ;;
        *)
          if nf_lifecycle_transition_allowed "$source" "$target"; then
            printf 'illegal transition unexpectedly allowed: %s\n' "$transition" >&2
            return 1
          fi
          [[ "$NF_LIFECYCLE_REASON" == *"${source} -> ${target}"* ]] || return 1
          ;;
      esac
    done
  done
}

nf_make_verification_artefact() {
  local identifier="$1"
  local target="$2"
  local body="$3"
  local prior="${4:-proposed}"
  local artefact="${NF_SERIES_DIR}/.forge/staging/artefacts/${identifier}"

  mkdir -p "${artefact}/files"
  printf '%s\n' '---' "status: ${prior}" '---' "$body" > "${artefact}/files/content.md"
  printf '%s\t%s\t%s\t%s\t\t\n' \
    "$target" "files/content.md" "$prior" "accepted" > "${artefact}/manifest.tsv"
}

nf_add_verification_artefact_file() {
  local identifier="$1"
  local source_name="$2"
  local target="$3"
  local body="$4"
  local artefact="${NF_SERIES_DIR}/.forge/staging/artefacts/${identifier}"

  printf '%s\n' '---' 'status: proposed' '---' "$body" > "${artefact}/files/${source_name}"
  printf '%s\t%s\t%s\t%s\t\t\n' \
    "$target" "files/${source_name}" "proposed" "accepted" >> "${artefact}/manifest.tsv"
}

nf_validate_and_issue() {
  local identifier="$1"

  nf_promotion_validate_artifact "$NF_SERIES_DIR" "$identifier"
  nf_confirmation_issue "$identifier" "$NF_PROMOTION_ARTEFACT_HASH"
  NF_VERIFICATION_TOKEN="$NF_CONFIRMATION_TOKEN"
}

nf_promote_verification_artefact() {
  local identifier="$1"

  nf_validate_and_issue "$identifier"
  nf_promote "$NF_SERIES_DIR" "$identifier" "$NF_VERIFICATION_TOKEN"
  export NF_VERIFICATION_TRANSACTION="$NF_PROMOTION_TRANSACTION_ID"
}

nf_tree_checksums() {
  local root="$1"
  local file

  while IFS= read -r file; do
    printf '%s  %s\n' "$(nf_sha256 "$file")" "${file#"$root"/}"
  done < <(find "$root" -type f -print | LC_ALL=C sort)
}

nf_hash_without_status() {
  local source="$1"
  local destination="$2"

  python3 -c '
import pathlib, sys
source = pathlib.Path(sys.argv[1]).read_bytes()
lines = source.splitlines(keepends=True)
pathlib.Path(sys.argv[2]).write_bytes(b"".join(
    line for line in lines if not line.startswith(b"status:")
))
' "$source" "$destination"
  nf_sha256 "$destination"
}

nf_statusless_tree_checksums() {
  local root="$1"
  local file stripped count=0

  while IFS= read -r file; do
    stripped="${NF_TEST_TMP}/statusless-${count}"
    printf '%s  %s\n' "$(nf_hash_without_status "$file" "$stripped")" "${file#"$root"/}"
    count=$((count + 1))
  done < <(find "$root" -type f -name '*.md' -print | LC_ALL=C sort)
}

nf_remove_fixture_statuses() {
  local file temporary

  while IFS= read -r file; do
    temporary="${file}.legacy"
    python3 -c '
import pathlib, sys
path = pathlib.Path(sys.argv[1])
lines = path.read_bytes().splitlines(keepends=True)
pathlib.Path(sys.argv[2]).write_bytes(b"".join(
    line for line in lines if not line.startswith(b"status:")
))
' "$file" "$temporary"
    mv "$temporary" "$file"
  done < <(find "$NF_SERIES_DIR" -type f -name '*.md' -print)
}
