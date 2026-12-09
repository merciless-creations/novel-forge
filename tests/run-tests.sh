#!/usr/bin/env bash
#
# Novel Forge test runner.
#
# Runs the static analysis and unit test suites. Every test sandboxes HOME and
# the install marker, so running this never touches a real installation.
#
# Usage:
#   ./tests/run-tests.sh            # lint + unit tests
#   ./tests/run-tests.sh lint       # static analysis only
#   ./tests/run-tests.sh unit       # bats suites only
#   ./tests/run-tests.sh pins       # validator pins match a build of this tree
#   ./tests/run-tests.sh container  # end-to-end install in a throwaway image
#   ./tests/run-tests.sh os-boundary # real-UID write prevention in a throwaway image
#   ./tests/run-tests.sh upgrade    # released version upgraded to this tree

set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${TESTS_DIR}/.." && pwd)"

RED=$'\033[0;31m'
GREEN=$'\033[0;32m'
YELLOW=$'\033[1;33m'
BOLD=$'\033[1m'
RESET=$'\033[0m'

say() { printf '%s\n' "$*"; }
heading() { printf '\n%s%s%s\n' "${BOLD}" "$*" "${RESET}"; }
pass() { printf '%s  ok%s  %s\n' "${GREEN}" "${RESET}" "$*"; }
fail() { printf '%s fail%s  %s\n' "${RED}" "${RESET}" "$*"; }
note() { printf '%s note%s  %s\n' "${YELLOW}" "${RESET}" "$*"; }

require_tool() {
  local tool="$1" install_hint="$2"

  if ! command -v "$tool" >/dev/null 2>&1; then
    fail "${tool} is not installed"
    say "       install it with: ${install_hint}"
    return 1
  fi
}

# Shell sources that are plain bash and can be parsed directly. Bats suites use
# @test syntax, which shellcheck cannot parse, so they are excluded here and
# covered by running them instead.
shell_sources() {
  printf '%s\n' \
    "${REPO_ROOT}/setup.sh" \
    "${REPO_ROOT}/bin/novel-forge" \
    "${REPO_ROOT}/lib/platform.sh" \
    "${REPO_ROOT}/lib/notify.sh" \
    "${REPO_ROOT}/lib/version.sh" \
    "${REPO_ROOT}/lib/migrations.sh" \
    "${REPO_ROOT}/lib/intake.sh" \
    "${REPO_ROOT}/lib/deploy.sh" \
    "${REPO_ROOT}/lib/watcher.sh" \
    "${REPO_ROOT}/lib/lifecycle.sh" \
    "${REPO_ROOT}/lib/findings.sh" \
    "${REPO_ROOT}/lib/ledger.sh" \
    "${REPO_ROOT}/lib/metadata.sh" \
    "${REPO_ROOT}/lib/service_account.sh" \
    "${REPO_ROOT}/lib/confirm.sh" \
    "${REPO_ROOT}/lib/promotion.sh" \
    "${REPO_ROOT}/lib/untrusted.sh" \
    "${REPO_ROOT}/lib/secrets.sh" \
    "${REPO_ROOT}/lib/secret_validation.sh" \
    "${REPO_ROOT}/lib/verification.sh" \
    "${REPO_ROOT}/lib/health_probe.sh" \
    "${REPO_ROOT}/tests/verify-os-write-prevention.sh" \
    "${REPO_ROOT}/tests/os-boundary-container.sh" \
    "${REPO_ROOT}/tests/check-mcp-components.sh" \
    "${REPO_ROOT}/tests/check-validator-rule-docs.sh" \
    "${REPO_ROOT}/tests/check-validator-pins.sh" \
    "${REPO_ROOT}/tests/update-validator-pins.sh" \
    "${REPO_ROOT}/tests/container-install.sh" \
    "${REPO_ROOT}/tests/container-upgrade.sh" \
    "${REPO_ROOT}/pins.env" \
    "${REPO_ROOT}/tests/helpers/common.bash" \
    "${REPO_ROOT}/tests/helpers/fixtures.bash" \
    "${REPO_ROOT}/tests/helpers/canon.bash" \
    "${REPO_ROOT}/tests/run-tests.sh"
}

run_lint() {
  heading "Static analysis"

  require_tool shellcheck "apt-get install shellcheck  |  brew install shellcheck" || return 1

  local -a sources=()
  local source
  while IFS= read -r source; do
    [[ -n "$source" ]] || continue
    if [[ ! -f "$source" ]]; then
      fail "missing source file: ${source}"
      return 1
    fi
    sources+=("$source")
  done < <(shell_sources)

  local status=0

  if (cd "${REPO_ROOT}" && shellcheck -x "${sources[@]}"); then
    pass "shellcheck (${#sources[@]} files)"
  else
    fail "shellcheck"
    status=1
  fi

  local script
  for script in "${sources[@]}"; do
    if ! bash -n "$script"; then
      fail "syntax error in ${script#"${REPO_ROOT}/"}"
      status=1
    fi
  done
  [[ $status -eq 0 ]] && pass "bash -n (${#sources[@]} files)"

  return $status
}

# Structural rules that are not expressible as a unit test because they are
# about the shape of the repository rather than the behaviour of a function.
run_checks() {
  heading "Repository checks"

  local status=0
  local dir name declared readme_listed

  if [[ -e "${REPO_ROOT}/AI Prompt.md" ]] || grep -qiE '^> *You are (a|the) ' "${REPO_ROOT}/AGENTS.md" 2>/dev/null; then
    fail "editorial instructions are at the repository root; payload belongs in templates/"
    status=1
  else
    pass "root instructions describe the installer, not the editorial agent"
  fi

  for dir in "${REPO_ROOT}"/templates/skills/*/; do
    [[ -d "$dir" ]] || continue
    name="$(basename "$dir")"
    if [[ ! -f "${dir}SKILL.md" ]]; then
      fail "skill ${name} has no SKILL.md"
      status=1
      continue
    fi
    declared="$(awk 'NR==1 && $0 != "---" { exit } NR>1 && $0 == "---" { exit } /^name: / { sub(/^name: /, ""); print; exit }' "${dir}SKILL.md")"
    if [[ "$declared" != "$name" ]]; then
      fail "skill ${name} declares name '${declared:-<none>}' in its frontmatter"
      status=1
    fi
    if ! awk 'NR==1 && $0 != "---" { exit } NR>1 && $0 == "---" { exit } /^description: .+/ { found = 1; exit } END { exit found ? 0 : 1 }' "${dir}SKILL.md"; then
      fail "skill ${name} has no description in its frontmatter"
      status=1
    fi
  done
  [[ $status -eq 0 ]] && pass "skill frontmatter"

  for dir in "${REPO_ROOT}"/templates/skills/*/; do
    [[ -d "$dir" ]] || continue
    name="$(basename "$dir")"
    readme_listed=$(grep -c "${name}/" "${REPO_ROOT}/README.md" || true)
    if [[ "$readme_listed" -eq 0 ]]; then
      fail "skill ${name} is deployed but absent from README.md"
      status=1
    fi
  done
  [[ $status -eq 0 ]] && pass "documentation lists every deployed skill"

  local narrative_skill reference source_reference section
  narrative_skill="${REPO_ROOT}/templates/skills/narrative-workshop/SKILL.md"
  reference="$(awk -F'`' '/^Local reference: `/{ print $2; exit }' "$narrative_skill")"
  if [[ "$reference" != ".opencode/references/narrative-patterns.md" ]]; then
    fail "narrative-workshop does not cite the deployed narrative reference"
    status=1
  else
    source_reference="${REPO_ROOT}/templates/${reference#.opencode/}"
    if [[ ! -f "$source_reference" ]]; then
      fail "narrative-workshop cites missing local reference ${reference}"
      status=1
    else
      while IFS= read -r section; do
        [[ -n "$section" ]] || continue
        if ! grep -Fqx "## ${section}" "$source_reference"; then
          fail "narrative-workshop cites missing reference section '${section}'"
          status=1
        fi
      done < <(awk -F'`' '/^Reference sections:$/ { listing=1; next }
                          listing && /^- `[^`]+`$/ { print $2; next }
                          listing { exit }' "$narrative_skill")
    fi
  fi
  [[ $status -eq 0 ]] && pass "narrative-workshop local reference citations resolve"

  local shipped_reference
  for shipped_reference in "${REPO_ROOT}"/templates/references/*.md; do
    [[ -f "$shipped_reference" ]] || continue
    if ! grep -Fq "$(basename "$shipped_reference")" "${REPO_ROOT}/README.md"; then
      fail "reference $(basename "$shipped_reference") is shipped but absent from README.md"
      status=1
    fi
  done
  [[ $status -eq 0 ]] && pass "documentation lists every deployed reference"

  local workshop_tombstone
  workshop_tombstone="$(awk -F'|' '$1 == "ai-writers-workshop" { print $2 "|" $3 "|" $4 "|" $5 }' \
    "${REPO_ROOT}/mcp-components.conf")"
  if [[ "$workshop_tombstone" != "orphaned|no||" ]]; then
    fail "AI Writers Workshop inventory entry is not a withdrawn-component tombstone"
    status=1
  fi

  local stale_surface=false
  if grep -q 'NF_WRITERS_WORKSHOP_\|NF_WITH_WRITERS_WORKSHOP\|--with-ai-writers-workshop' \
       "${REPO_ROOT}/setup.sh" "${REPO_ROOT}/pins.env" \
       "${REPO_ROOT}/lib/verification.sh" "${REPO_ROOT}/opencode.json"; then
    stale_surface=true
  fi
  if grep -q 'ai-writers-workshop\|analyze_narrative\|list_archetypes\|list_plotlines' \
       "${REPO_ROOT}/templates/AGENTS.md" \
       "${REPO_ROOT}/templates/skills/narrative-workshop/SKILL.md"; then
    stale_surface=true
  fi
  if [[ "$stale_surface" == true ]]; then
    fail "active AI Writers Workshop runtime surface remains"
    status=1
  else
    pass "withdrawn AI Writers Workshop has no active runtime surface"
  fi

  local narrative_reference="${REPO_ROOT}/templates/references/narrative-patterns.md"
  local required_notice
  for required_notice in \
    'https://github.com/angrysky56/ai_writers_workshop' \
    'c160a299706dd0cd1dc9ae114b97aba905e9261d' \
    'Copyright (c) 2025 Tyler Blaine Hall' \
    'Permission is hereby granted, free of charge' \
    'OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE'; do
    if ! grep -Fq "$required_notice" "$narrative_reference"; then
      fail "narrative reference attribution is incomplete: ${required_notice}"
      status=1
    fi
  done
  [[ $status -eq 0 ]] && pass "narrative reference attribution and licence"

  local command
  while IFS= read -r command; do
    if ! grep -q "novel-forge ${command}" "${REPO_ROOT}/README.md"; then
      fail "author command '${command}' is not documented in README.md"
      status=1
    fi
  done < <(awk '/^Author commands:/ { listing = 1; next }
                listing && /^[[:space:]]+[a-z]/ { print $1; next }
                listing && NF == 0 { exit }' "${REPO_ROOT}/bin/novel-forge")
  [[ $status -eq 0 ]] && pass "documentation lists every author command"

  # A target that exists but appears in no document is a target nobody runs.
  # This list has grown three times and the documentation caught up late every
  # time: os-boundary and upgrade were both undocumented for their whole lives.
  # The arms matched here are the ones naming a single target, so the default,
  # the help flag, and the unknown-target catch-all are left out on purpose.
  local target
  while IFS= read -r target; do
    if ! grep -Fq "run-tests.sh ${target}" "${REPO_ROOT}/README.md"; then
      fail "test target '${target}' is not documented in README.md"
      status=1
    fi
  done < <(awk 'match($0, /^[[:space:]]+[a-z-]+\) run_[a-z_]+ \|\|/) {
                  sub(/^[[:space:]]+/, "")
                  sub(/\).*/, "")
                  print
                }' "${REPO_ROOT}/tests/run-tests.sh")
  [[ $status -eq 0 ]] && pass "documentation lists every test target"

  # Every flag the installer accepts is a promise to someone reading the README.
  # An undocumented flag is one the author never finds, and a flag the README
  # names that setup no longer parses sends them to an error. The flags are read
  # from the dispatch rather than from usage(), because usage() is prose that can
  # drift from what the parser actually accepts.
  local flag
  while IFS= read -r flag; do
    if ! grep -Fq -- "$flag" "${REPO_ROOT}/README.md"; then
      fail "installer flag '${flag}' is not documented in README.md"
      status=1
    fi
  done < <(awk 'match($0, /^[[:space:]]+--[a-z-]+(\|-[a-z])?\)/) {
                  sub(/^[[:space:]]+/, "")
                  sub(/[|)].*/, "")
                  print
                }' "${REPO_ROOT}/setup.sh")
  [[ $status -eq 0 ]] && pass "documentation lists every installer flag"

  # The upgrade guide tells the reader which version this installer provides, so
  # they can compare it against what --status reports. That number went stale the
  # moment a migration landed without anyone opening the README. Comparing it to
  # its source keeps the guide honest without relying on someone remembering.
  local framework_version
  framework_version="$(awk -F'"' '/^NF_FRAMEWORK_VERSION=/ { print $2 }' "${REPO_ROOT}/lib/version.sh")"
  if [[ -z "$framework_version" ]]; then
    fail "could not read NF_FRAMEWORK_VERSION from lib/version.sh"
    status=1
  elif ! grep -Fq "**${framework_version}**" "${REPO_ROOT}/README.md"; then
    fail "README.md does not state the framework version ${framework_version}"
    status=1
  else
    pass "documentation states the framework version this tree provides"
  fi

  # A skill that tells the agent to write findings without naming the record
  # format gets Markdown, and the author command reads only *.json, so the
  # findings exist on disk and the author never sees one. A real import did
  # exactly that before this check existed.
  local file
  for file in "${REPO_ROOT}"/templates/skills/*/SKILL.md; do
    [[ -f "$file" ]] || continue
    grep -q 'staging/findings/' "$file" || continue
    if ! grep -q '"identifier"' "$file"; then
      fail "skill $(basename "$(dirname "$file")") writes findings without stating the JSON record format"
      status=1
    fi
  done
  [[ $status -eq 0 ]] && pass "every skill that writes findings states the record format"

  return $status
}

run_unit() {
  heading "Unit tests"

  require_tool bats "apt-get install bats  |  brew install bats-core" || return 1
  require_tool go "https://go.dev/dl/  (the promotion gate suite builds the validator)" || return 1

  local -a suites=()
  local suite
  while IFS= read -r suite; do
    [[ -n "$suite" ]] || continue
    suites+=("$suite")
  done < <(find "${TESTS_DIR}" -maxdepth 1 -name '*.bats' -print | sort)

  if [[ ${#suites[@]} -eq 0 ]]; then
    fail "no .bats suites found in ${TESTS_DIR}"
    return 1
  fi

  # A stray HOME or marker override from the caller's environment would make
  # results depend on the machine running them. Sandboxing happens per test,
  # but the marker path is read at library load time, so clear it here too.
  local status=0
  if env -u NF_INSTALL_MARKER -u NF_CONFIG_DIR -u NF_NOVELS_DIR \
    bats "${suites[@]}"; then
    pass "bats (${#suites[@]} suites)"
  else
    fail "bats"
    status=1
  fi

  return $status
}

run_pins() {
  heading "Validator pins"

  require_tool go "https://go.dev/dl/  (the pin check builds the validator)" || return 1

  if "${REPO_ROOT}/tests/check-validator-pins.sh"; then
    pass "validator pins"
    return 0
  fi
  fail "validator pins"
  return 1
}

run_container() {
  heading "Container install"
  "${REPO_ROOT}/tests/container-install.sh"
}

run_os_boundary() {
  heading "OS write prevention"
  "${REPO_ROOT}/tests/os-boundary-container.sh"
}

run_upgrade() {
  heading "Released version upgrade"
  "${REPO_ROOT}/tests/container-upgrade.sh"
}

main() {
  local target="${1:-all}"
  local status=0

  case "$target" in
    lint) run_lint || status=1 ;;
    checks) run_checks || status=1 ;;
    unit) run_unit || status=1 ;;
    pins) run_pins || status=1 ;;
    container) run_container || status=1 ;;
    os-boundary) run_os_boundary || status=1 ;;
    upgrade) run_upgrade || status=1 ;;
    all)
      run_lint || status=1
      run_checks || status=1
      run_pins || status=1
      run_unit || status=1
      ;;
    -h | --help)
      say "Usage: ${BASH_SOURCE[0]##*/} [all|lint|checks|pins|unit|container|os-boundary|upgrade]"
      say ""
      say "  all          lint, repository checks, pins, and unit suites (default)"
      say "  pins         verify pins.env describes a build of this tree"
      say "  container    end-to-end install in a disposable Linux image"
      say "  os-boundary  real-UID write prevention battery in a disposable image"
      say "  upgrade      the last released version upgraded to this tree"
      say ""
      say "The container, os-boundary, and upgrade targets are excluded from"
      say "'all'. All three need Docker and network access, os-boundary creates"
      say "a real operating system account to attempt real writes as it, and"
      say "upgrade needs a provider credential in NF_CONTAINER_AUTH_FILE."
      return 0
      ;;
    *)
      fail "unknown target: ${target}"
      say "       valid targets: all, lint, checks, pins, unit, container, os-boundary, upgrade"
      return 1
      ;;
  esac

  if [[ $status -eq 0 ]]; then
    heading "All checks passed"
  else
    heading "Checks failed"
    note "no installation was modified; every suite runs in a sandboxed HOME"
  fi

  return $status
}

main "$@"
