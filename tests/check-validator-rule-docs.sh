#!/usr/bin/env bash

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
COMMITTED_DOCS="${1:-${REPO_ROOT}/validator/RULES.md}"
GENERATED_DOCS="$(mktemp "${TMPDIR:-/tmp}/novel-forge-rule-docs.XXXXXX")"
trap 'rm -f "${GENERATED_DOCS}"' EXIT

if ! (cd "${REPO_ROOT}/validator" && GOPROXY=off GOSUMDB=off go run ./cmd/novel-forge-validator rule-docs > "${GENERATED_DOCS}"); then
  printf 'failed to generate validator rule documentation\n' >&2
  exit 1
fi

if cmp -s "${COMMITTED_DOCS}" "${GENERATED_DOCS}"; then
  exit 0
fi

printf 'validator rule documentation diverges from the rule table: %s\n' "${COMMITTED_DOCS}" >&2
diff -u "${COMMITTED_DOCS}" "${GENERATED_DOCS}" >&2
exit 1
