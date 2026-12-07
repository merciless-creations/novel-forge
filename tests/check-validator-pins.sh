#!/usr/bin/env bash
#
# Verifies that the validator checksums in pins.env describe the validator in
# this tree.
#
# The installer downloads a published binary and refuses it unless it matches
# the pinned checksum, so a pin that has drifted away from the source does not
# fail here, it fails on the author's machine with a checksum mismatch and no
# way forward. That is what happened: the first hand-written pins were never
# updated as the rule set changed, and every one of the four was wrong.
#
# Go builds the same bytes from the same tree when CGO is disabled and -trimpath
# is set, which is what makes this comparison meaningful rather than flaky.

set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${TESTS_DIR}/.." && pwd)"
PINS_FILE="${REPO_ROOT}/pins.env"
VALIDATOR_DIR="${REPO_ROOT}/validator"

BUILD_DIR=""
cleanup() { [[ -n "$BUILD_DIR" ]] && rm -rf "$BUILD_DIR"; return 0; }
trap cleanup EXIT

pin_value() {
  awk -F= -v key="$1" '$1 == key { print $2; found = 1 } END { if (!found) exit 1 }' \
    "$PINS_FILE"
}

# Guards the property every pin depends on. A binary carrying vcs.revision and
# vcs.modified has different bytes on every commit and whenever the tree is
# dirty, so the pins below could never be satisfied. Comparing checksums would
# still fail, but it would blame the pins instead of the build flag that broke
# them, which is a day of confusion rather than one line of output.
vcs_stamp_is_absent() {
  local build_dir="$1" sample stamps

  sample="$(find "$build_dir" -type f -name '*-linux-amd64' -print -quit)"
  if [[ -z "$sample" ]]; then
    printf 'check-validator-pins: the build produced no linux-amd64 artefact\n' >&2
    return 1
  fi

  stamps="$(go version -m "$sample" | awk '$2 ~ /^vcs[.=]/ { print $2 }')"
  if [[ -n "$stamps" ]]; then
    printf 'check-validator-pins: the validator embeds version control state\n' >&2
    printf '%s\n' "$stamps" | sed 's/^/       /' >&2
    printf '       These bytes change on every commit, so no pin can match.\n' >&2
    printf '       Restore -buildvcs=false in validator/Makefile.\n' >&2
    return 1
  fi
}

main() {
  local version status=0 line name expected actual

  if ! command -v go > /dev/null 2>&1; then
    printf 'check-validator-pins: go is not installed\n' >&2
    printf '       install it from https://go.dev/dl/ and re-run\n' >&2
    return 1
  fi

  version="$(pin_value NF_VALIDATOR_VERSION)" || {
    printf 'check-validator-pins: pins.env does not set NF_VALIDATOR_VERSION\n' >&2
    return 1
  }

  BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/novel-forge-pins.XXXXXX")"

  if ! make --no-print-directory -C "$VALIDATOR_DIR" build DIST="$BUILD_DIR" VERSION="$version" > /dev/null; then
    printf 'check-validator-pins: the validator did not build\n' >&2
    return 1
  fi

  if ! vcs_stamp_is_absent "$BUILD_DIR"; then
    return 1
  fi

  while IFS= read -r line; do
    [[ "$line" == NF_VALIDATOR_SHA256_*=* ]] || continue
    name="${line%%=*}"
    actual="${line#*=}"
    if ! expected="$(pin_value "$name")"; then
      printf 'check-validator-pins: pins.env is missing %s\n' "$name" >&2
      status=1
      continue
    fi
    if [[ "$expected" != "$actual" ]]; then
      printf 'check-validator-pins: %s is stale\n' "$name" >&2
      printf '       pins.env:   %s\n' "$expected" >&2
      printf '       this tree:  %s\n' "$actual" >&2
      status=1
    fi
  done < <(make --no-print-directory -C "$VALIDATOR_DIR" checksums DIST="$BUILD_DIR" VERSION="$version")

  if [[ $status -ne 0 ]]; then
    printf '\n       Regenerate them with:\n' >&2
    printf '         ./tests/update-validator-pins.sh\n' >&2
    printf '       then publish a release built from the same commit.\n' >&2
    return 1
  fi

  printf 'validator pins match a build of this tree (version %s)\n' "$version"
}

main "$@"
