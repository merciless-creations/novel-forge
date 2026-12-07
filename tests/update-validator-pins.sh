#!/usr/bin/env bash
#
# Regenerates the validator pins in pins.env from a real build of this tree.
#
# Usage:
#   ./tests/update-validator-pins.sh            # re-pin at the current version
#   ./tests/update-validator-pins.sh 0.9.0      # re-pin at a new version
#
# The version appears in three coupled places: the artefact filename, the
# release tag in the download URL, and the four checksums, which all change
# because the version is linked into the binary. Updating one by hand and
# missing another produces an installer that downloads the wrong file or
# refuses the right one, so this script owns all three together.
#
# After running it, publish a release built from the same commit. The checksums
# describe this source, not whatever a release workflow happens to build later.

set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${TESTS_DIR}/.." && pwd)"
PINS_FILE="${REPO_ROOT}/pins.env"
VALIDATOR_DIR="${REPO_ROOT}/validator"

# The EXIT trap runs after main has returned, so the directory it removes
# cannot be one of main's locals.
BUILD_DIR=""
cleanup() { [[ -n "$BUILD_DIR" ]] && rm -rf "$BUILD_DIR"; return 0; }
trap cleanup EXIT

main() {
  local version temporary line name value

  if ! command -v go > /dev/null 2>&1; then
    printf 'update-validator-pins: go is not installed\n' >&2
    printf '       install it from https://go.dev/dl/ and re-run\n' >&2
    return 1
  fi

  version="${1:-}"
  if [[ -z "$version" ]]; then
    version="$(awk -F= '$1 == "NF_VALIDATOR_VERSION" { print $2 }' "$PINS_FILE")"
  fi
  if [[ -z "$version" ]]; then
    printf 'update-validator-pins: no version given and pins.env does not set one\n' >&2
    return 1
  fi

  BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/novel-forge-pins.XXXXXX")"

  make --no-print-directory -C "$VALIDATOR_DIR" build DIST="$BUILD_DIR" VERSION="$version" > /dev/null

  temporary="${PINS_FILE}.tmp.$$"
  cp "$PINS_FILE" "$temporary"

  replace_pin "$temporary" NF_VALIDATOR_VERSION "$version"
  replace_pin "$temporary" NF_VALIDATOR_RELEASE_BASE \
    "https://github.com/merciless-creations/novel-forge/releases/download/v${version}"

  while IFS= read -r line; do
    [[ "$line" == NF_VALIDATOR_SHA256_*=* ]] || continue
    name="${line%%=*}"
    value="${line#*=}"
    replace_pin "$temporary" "$name" "$value"
  done < <(make --no-print-directory -C "$VALIDATOR_DIR" checksums DIST="$BUILD_DIR" VERSION="$version")

  mv "$temporary" "$PINS_FILE"
  printf 'pins.env now describes validator %s built from this tree\n' "$version"
  printf 'Publish a release tagged v%s built from this commit.\n' "$version"
}

replace_pin() {
  local file="$1" key="$2" value="$3" temporary

  temporary="${file}.pin.$$"
  awk -F= -v key="$key" -v value="$value" '
    $1 == key { printf "%s=%s\n", key, value; found = 1; next }
    { print }
    END { if (!found) { printf "%s=%s\n", key, value } }
  ' "$file" > "$temporary"
  mv "$temporary" "$file"
}

main "$@"
