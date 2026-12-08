#!/usr/bin/env bash
#
# End-to-end installer test against a disposable Linux image.
#
# The unit suites exercise setup.sh one function at a time against a sandboxed
# HOME. This runs the whole script on a machine that has never seen Novel
# Forge: real apt, real git, real systemd user units, real file layout.
#
# With no model provider configured — the normal state of a CI runner — the
# install is expected to FAIL at review verification. That is the behaviour
# under test. An installer that reported success on a machine that cannot
# review a chapter would be lying, and this is the test that says so.
#
# Set NF_CONTAINER_EXPECT=verified when a provider credential is available to
# assert the fully green path instead.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="novel-forge-test:container"
CONTAINER="novel-forge-install-test-$$"
EXPECT="${NF_CONTAINER_EXPECT:-unverified-review}"

RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[1;33m'; NC=$'\033[0m'
FAILURES=0

pass() { echo "${GREEN}ok${NC}   $1"; }
note() { echo "${YELLOW}note${NC} $1"; }
fail() { echo "${RED}FAIL${NC} $1"; FAILURES=$((FAILURES + 1)); }

cleanup() {
  if [[ -n "${NF_CONTAINER_KEEP:-}" ]]; then
    note "keeping diagnostic container: ${CONTAINER}"
    return 0
  fi
  docker rm --force "$CONTAINER" > /dev/null 2>&1 || true
}
trap cleanup EXIT

require_docker() {
  if ! command -v docker > /dev/null 2>&1; then
    echo "${RED}docker is required for the container target.${NC}" >&2
    echo "Install Docker Engine: https://docs.docker.com/engine/install/" >&2
    exit 1
  fi
  if ! docker info > /dev/null 2>&1; then
    echo "${RED}docker is installed but not running or not permitted for this user.${NC}" >&2
    exit 1
  fi
}

in_container() {
  docker exec "$CONTAINER" "$@"
}

as_novelist() {
  docker exec --user novelist --workdir /home/novelist "$CONTAINER" \
    env HOME=/home/novelist XDG_RUNTIME_DIR=/run/user/1001 bash -lc "$1"
}

# A file exists inside the container.
assert_file() {
  if in_container test -f "$1"; then pass "$2"; else fail "$2 (missing $1)"; fi
}

assert_no_file() {
  if in_container test -e "$1"; then fail "$2 (unexpectedly present: $1)"; else pass "$2"; fi
}

assert_dir() {
  if in_container test -d "$1"; then pass "$2"; else fail "$2 (missing $1)"; fi
}

assert_contains() {
  if printf '%s' "$1" | grep -qF -- "$2"; then
    pass "$3"
  else
    fail "$3 (expected to find: $2)"
  fi
}

assert_absent() {
  if printf '%s' "$1" | grep -qF -- "$2"; then
    fail "$3 (unexpectedly found: $2)"
  else
    pass "$3"
  fi
}

build_image() {
  echo "Building ${IMAGE}..."
  docker build --quiet --tag "$IMAGE" "${REPO_ROOT}/tests/container" > /dev/null
}

start_container() {
  echo "Starting ${CONTAINER}..."
  # systemd needs a writable cgroup hierarchy and the host namespace. This is
  # the documented way to run it under Docker and is why the target is opt-in
  # rather than part of the default suite.
  docker run --detach --name "$CONTAINER" \
    --privileged --cgroupns=host \
    --volume /sys/fs/cgroup:/sys/fs/cgroup:rw \
    "$IMAGE" > /dev/null

  local spins=0
  until in_container systemctl is-system-running > /dev/null 2>&1; do
    spins=$((spins + 1))
    if [[ $spins -gt 60 ]]; then
      echo "${RED}systemd did not reach a running state inside the container.${NC}" >&2
      in_container systemctl is-system-running || true
      exit 1
    fi
    sleep 2
  done

  in_container loginctl enable-linger novelist > /dev/null 2>&1 || true

  spins=0
  until as_novelist 'systemctl --user show-environment > /dev/null 2>&1'; do
    spins=$((spins + 1))
    if [[ $spins -gt 30 ]]; then
      echo "${RED}the user systemd session never became available.${NC}" >&2
      exit 1
    fi
    sleep 2
  done
}

copy_repo() {
  # The working tree, not HEAD: this target must test what is about to be
  # committed, including files that are not staged yet.
  local bundle="${TMPDIR:-/tmp}/novel-forge-container-$$.tar"
  ( cd "$REPO_ROOT" \
    && git ls-files --cached --others --exclude-standard -z \
       | xargs -0 tar --create --file "$bundle" )
  in_container mkdir -p /home/novelist/novel-forge
  docker cp "$bundle" "${CONTAINER}:/tmp/repo.tar"
  rm -f "$bundle"
  in_container tar --extract --file /tmp/repo.tar --directory /home/novelist/novel-forge
  in_container chown -R novelist:novelist /home/novelist/novel-forge
}

stage_validator_artifact() {
  # The binary is built from the source in this very checkout rather than
  # downloaded, so the test describes the commit under test instead of whatever
  # was last released. Any commit that changes validator source moves the pins
  # ahead of the published release, and a download would then fetch the wrong
  # binary or none at all. Injection goes through the same local-artefact path
  # setup already supports, so checksum verification still runs.
  echo "Building the manuscript validator for the container..."
  local version
  version="$(grep '^NF_VALIDATOR_VERSION=' "${REPO_ROOT}/pins.env" | cut -d= -f2)"
  ( cd "${REPO_ROOT}/validator" &&
      CGO_ENABLED=0 GOOS=linux GOARCH=amd64 GOPROXY=off \
        go build -trimpath \
          -ldflags="-s -w -X github.com/merciless-creations/novel-forge/validator/internal/version.Build=${version}" \
          -o "${REPO_ROOT}/.container-validator" ./cmd/novel-forge-validator )

  VALIDATOR_SHA256="$(nf_sha256_of "${REPO_ROOT}/.container-validator")"
  in_container mkdir -p /opt/novel-forge
  docker cp "${REPO_ROOT}/.container-validator" \
    "${CONTAINER}:/opt/novel-forge/novel-forge-validator" > /dev/null
  in_container chmod 0755 /opt/novel-forge/novel-forge-validator
  rm -f "${REPO_ROOT}/.container-validator"

  # The checksum goes into the pins file rather than the environment because
  # setup sources pins.env, which assigns this variable unconditionally and so
  # overwrites anything exported before the run.
  as_novelist "cd novel-forge && sed -i \
    's|^NF_VALIDATOR_SHA256_LINUX_AMD64=.*|NF_VALIDATOR_SHA256_LINUX_AMD64=${VALIDATOR_SHA256}|' \
    pins.env"
}

nf_sha256_of() {
  sha256sum "$1" 2>/dev/null | awk '{print $1}' ||
    shasum -a 256 "$1" | awk '{print $1}'
}

stage_provider_credential() {
  [[ "$EXPECT" == verified ]] || return 0

  # A missing credential here is a hard stop rather than a fallback to the
  # unverified path. Falling back would turn "prove the install completes" into
  # "prove the install refuses", pass, and report a result for a run that never
  # happened.
  local auth="${NF_CONTAINER_AUTH_FILE:-}"
  if [[ -z "$auth" ]]; then
    fail "NF_CONTAINER_EXPECT=verified needs NF_CONTAINER_AUTH_FILE set to an opencode auth.json"
    exit 1
  fi
  if [[ ! -r "$auth" ]]; then
    fail "cannot read the provider credential at ${auth}"
    exit 1
  fi

  echo "Staging a provider credential so review verification can run..."

  # The directory tree is created as the author rather than by root, because a
  # root-owned ~/.local stops OpenCode creating its own state directory later
  # and the install fails for a reason that has nothing to do with the product.
  as_novelist 'mkdir -p ~/.local/share/opencode && chmod 700 ~/.local/share/opencode'
  docker cp "$auth" \
    "${CONTAINER}:/home/novelist/.local/share/opencode/auth.json" > /dev/null
  in_container chown novelist:novelist \
    /home/novelist/.local/share/opencode/auth.json
  in_container chmod 0600 /home/novelist/.local/share/opencode/auth.json
}

main() {
  require_docker
  build_image
  start_container
  copy_repo
  stage_validator_artifact
  stage_provider_credential

  echo ""
  echo "Running setup.sh end to end (optional components declined)..."
  local output status=0
  output="$(as_novelist "cd novel-forge && NF_VALIDATOR_ARTIFACT_FILE=/opt/novel-forge/novel-forge-validator bash setup.sh < /dev/null 2>&1")" || status=$?
  while IFS= read -r line; do printf '    %s\n' "$line"; done <<< "$output"
  echo ""
  echo "setup.sh exit status: ${status}"
  echo ""

  # Everything before review verification must have actually happened,
  # whichever way the run ended.
  # Only the verified path installs anything. When no provider is signed in
  # setup refuses during preflight, and asserting that files exist would be
  # asserting that the refusal failed to refuse.
  if [[ "$EXPECT" == verified ]]; then
    assert_dir  /home/novelist/novels "the novels repository was created"
    assert_dir  /home/novelist/novels/.git "the novels repository is a git repository"
    assert_file /home/novelist/novels/AGENTS.md "the editorial instructions were deployed"
    assert_file "/home/novelist/novels/AI Prompt.md" "the prose style rules were deployed"
    assert_dir  /home/novelist/novels/.inbox/tmp "the intake staging directory exists"
    assert_dir  /home/novelist/novels/.inbox/ready "the intake ready directory exists"
    assert_dir  /home/novelist/novels/.inbox/quarantine "the intake quarantine directory exists"
    assert_file /home/novelist/.local/bin/novel-forge-watcher "the watcher launcher was installed"
    assert_file /home/novelist/novels/.novel-forge/intake.sh "the intake library was deployed"

    local skill_count
    skill_count="$(in_container bash -c 'ls -1 /home/novelist/novels/.opencode/skills 2>/dev/null | wc -l' | tr -d '[:space:]')"
    if [[ "$skill_count" == "7" ]]; then
      pass "all seven editorial skills were deployed"
    else
      fail "all seven editorial skills were deployed (found ${skill_count})"
    fi

    if in_container bash -c 'ls -1 /home/novelist/novels/.opencode/skills 2>/dev/null' | grep -q '^openspec-'; then
      fail "contributor tooling stayed out of the author's repository"
    else
      pass "contributor tooling stayed out of the author's repository"
    fi

    local commits
    commits="$(as_novelist 'git -C ~/novels rev-list --count HEAD' | tr -d '[:space:]')"
    if [[ "${commits:-0}" -ge 1 ]]; then
      pass "the novels repository has an initial commit"
    else
      fail "the novels repository has an initial commit (found ${commits})"
    fi

    assert_file /home/novelist/.config/systemd/user/novel-forge-watcher.service "the watcher unit was written"
    assert_file /etc/systemd/system/novel-forge-opencode.service "the opencode unit was written as a system unit"
    assert_no_file /home/novelist/.config/systemd/user/novel-forge-opencode.service "no per-user opencode unit survives beside it"
    assert_contains "$(in_container cat /etc/systemd/system/novel-forge-opencode.service)" \
      "User=novel-forge-agent" "the installed opencode unit runs as the service account"
    assert_contains "$(in_container grep -c novel-forge-agent /home/novelist/.config/systemd/user/novel-forge-watcher.service || true)" \
      "0" "the watcher unit beside it names no service account"
    if as_novelist 'systemctl --user is-enabled novel-forge-watcher.service' > /dev/null 2>&1; then
      pass "the watcher unit was enabled"
    else
      fail "the watcher unit was enabled"
    fi

    # The secret store consolidation: nothing writes credentials to a shell rc.
    local bashrc
    bashrc="$(in_container bash -c 'cat /home/novelist/.bashrc 2>/dev/null || true')"
    assert_absent "$bashrc" "OPENAI_API_KEY" "no API key was written to the shell configuration"
    assert_absent "$bashrc" "MEM0_API_KEY" "the withdrawn Mem0 credential was not reintroduced"
  fi

  # Declined optional components must leave nothing behind.
  if in_container test -d /home/novelist/.local/share/mcp-servers/graphiti; then
    fail "a declined Graphiti install left nothing behind"
  else
    pass "a declined Graphiti install left nothing behind"
  fi
  if in_container bash -c 'docker ps -a 2>/dev/null | grep -q falkordb'; then
    fail "a declined Graphiti install created no database container"
  else
    pass "a declined Graphiti install created no database container"
  fi

  case "$EXPECT" in
    verified)
      if [[ $status -eq 0 ]]; then
        pass "the install completed with a verified review capability"
      else
        fail "the install completed with a verified review capability (exit ${status})"
      fi
      assert_contains "$output" "Review capability verified" "the review verification reported its provider"
      assert_file /home/novelist/.config/novel-forge/install-state "the install marker was written"
      ;;
    unverified-review)
      note "no model provider is signed in, so setup is expected to refuse this machine"
      if [[ $status -ne 0 ]]; then
        pass "the install refused a machine with no model provider"
      else
        fail "the install refused a machine with no model provider (exit 0)"
      fi
      assert_contains "$output" "no provider credentials" "the failure named the missing provider"
      assert_contains "$output" "opencode auth login" "the failure stated an actionable next step"
      assert_absent "$output" "Setup complete" "no completion banner was printed"
      assert_absent "$output" "Novels directory created" "the refusal came before anything was created"
      if in_container test -f /home/novelist/.config/novel-forge/install-state; then
        fail "no install marker claims a version the install never reached"
      else
        pass "no install marker claims a version the install never reached"
      fi

      local status_output
      status_output="$(as_novelist 'cd novel-forge && bash setup.sh --status < /dev/null 2>&1')" || true
      assert_absent "$status_output" "already at version" "a failed install is not reported as current"
      ;;
    *)
      fail "unknown expectation: ${EXPECT}"
      ;;
  esac

  echo ""
  if [[ $FAILURES -eq 0 ]]; then
    echo "${GREEN}container install checks passed${NC}"
    return 0
  fi
  echo "${RED}${FAILURES} container install check(s) failed${NC}"
  return 1
}

main "$@"
