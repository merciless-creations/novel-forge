#!/usr/bin/env bats
# noqa: SIZE_OK — Group 11 is one integration pass over eight related installer outcomes.

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh"
  NF_TEST_CHECK="${NF_REPO_ROOT}/tests/check-mcp-components.sh"
  NF_TEST_FIXTURES="${NF_REPO_ROOT}/tests/fixtures/mcp-verification"
  NF_TEST_BIN="${NF_TEST_TMP}/bin"
  mkdir -p "$NF_TEST_BIN"
  cp "${NF_TEST_FIXTURES}/fake-opencode" "${NF_TEST_BIN}/opencode"
  cp "${NF_TEST_FIXTURES}/fake-validator" "${NF_TEST_BIN}/novel-forge-validator"
  chmod +x "${NF_TEST_BIN}/opencode" "${NF_TEST_BIN}/novel-forge-validator"
  printf '%s\n' '[user]' 'name = Verification Author' 'email = verification@example.invalid' \
    > "${HOME}/.gitconfig"
}

teardown() {
  nf_sandbox_teardown
}

@test "11.1 a clean install with every optional component declined preserves intake validation and review" {
  run env HOME="$HOME" PATH="${NF_TEST_BIN}:${PATH}" \
    NF_OPENCODE="${NF_TEST_BIN}/opencode" NF_TEST_SETUP="$NF_TEST_SETUP" \
    NF_TEST_VALIDATOR="${NF_TEST_BIN}/novel-forge-validator" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      preflight() { :; }
      install_system_deps() { :; }
      install_validator() {
        mkdir -p "$(dirname "$NF_VALIDATOR_BIN")"
        cp "$NF_TEST_VALIDATOR" "$NF_VALIDATOR_BIN"
        chmod +x "$NF_VALIDATOR_BIN"
      }
      install_services() { :; }
      nf_verify_managed_services() { return 0; }
      finish() { :; }

      fresh_install
      [[ "$(jq ".mcp | length" "$NF_NOVELS_DIR/opencode.json")" -eq 0 ]]

      printf "%s\n" "Mara watched the impossible sunrise." > "$NF_DROPZONE/chapter.md"
      NF_FILE_SETTLE_INTERVAL=0
      NF_FILE_SETTLE_TIMEOUT=1
      nf_process_drop "$NF_DROPZONE/chapter.md"
      ready_chapter="$(find "$NF_INBOX_READY_DIR" -type f -name chapter.md)"
      [[ -n "$ready_chapter" ]]

      validation_status=0
      "$NF_VALIDATOR_BIN" --format json "$ready_chapter" > "$NF_TEST_TMP/validation.json" || validation_status=$?
      [[ $validation_status -eq 1 ]]
      jq -e ".findings | length == 1" "$NF_TEST_TMP/validation.json" > /dev/null
    '

  [ "$status" -eq 0 ] || {
    printf '%s\n' "$output" >&3
    false
  }
  [[ "$output" == *"Graphiti Memory MCP declined"* ]]
  [[ "$output" == *"AI Writers Workshop MCP declined"* ]]
  [[ "$output" == *"Review capability verified with fixture/deterministic"* ]]
  [[ "$output" == *"Imported chapter.md"* ]]
}

@test "11.2 a clean opt-in install enables both components only after both MCP health checks pass" {
  cp "${NF_TEST_FIXTURES}/healthy-mcp-server" "${NF_TEST_BIN}/python3"
  chmod +x "${NF_TEST_BIN}/python3"
  run env HOME="$HOME" PATH="${NF_TEST_BIN}:${PATH}" \
    NF_OPENCODE="${NF_TEST_BIN}/opencode" OPENAI_API_KEY="sk-verification" \
    NF_TEST_SETUP="$NF_TEST_SETUP" NF_TEST_HEALTH_SERVER="${NF_TEST_FIXTURES}/healthy-mcp-server" \
    NF_TEST_VALIDATOR="${NF_TEST_BIN}/novel-forge-validator" bash -c '
      set -- --with-graphiti --with-ai-writers-workshop
      source "$NF_TEST_SETUP" > /dev/null
      preflight() { :; }
      install_system_deps() { :; }
      install_validator() {
        mkdir -p "$(dirname "$NF_VALIDATOR_BIN")"
        cp "$NF_TEST_VALIDATOR" "$NF_VALIDATOR_BIN"
        chmod +x "$NF_VALIDATOR_BIN"
      }
      install_docker_falkordb() { log_ok "FalkorDB fixture provisioned"; }
      install_uv() { :; }
      clone_pinned_repo_action() {
        component="$1"
        destination="$4"
        mkdir -p "$destination/.git"
        case "$component" in
          "Graphiti Memory MCP") mkdir -p "$destination/mcp_server"; : > "$destination/mcp_server/main.py" ;;
          "AI Writers Workshop MCP") mkdir -p "$destination/mcp_server"; : > "$destination/mcp_server/server.py" ;;
        esac
      }
      check_pinned_repo() { :; }
      install_graphiti_dependencies_action() {
        mkdir -p "$NF_GRAPHITI_DIR/mcp_server/.venv/bin"
        cp "$NF_TEST_HEALTH_SERVER" "$NF_GRAPHITI_DIR/mcp_server/.venv/bin/python"
        chmod +x "$NF_GRAPHITI_DIR/mcp_server/.venv/bin/python"
        NF_INSTALL_STRATEGY="fixture MCP server"
      }
      nf_validate_secret() { NF_SECRET_VALIDATION_REASON=""; return 0; }
      install_services() { :; }
      nf_verify_managed_services() { return 0; }
      finish() { :; }

      fresh_install
      jq -e "
        .mcp[\"graphiti-memory\"].enabled == true and
        .mcp[\"ai-writers-workshop\"].enabled == true and
        (.mcp[\"graphiti-memory\"].environment.NOVEL_FORGE_DISABLED_REASON // null) == null and
        (.mcp[\"ai-writers-workshop\"].environment.NOVEL_FORGE_DISABLED_REASON // null) == null
      " "$NF_NOVELS_DIR/opencode.json" > /dev/null
    '

  [ "$status" -eq 0 ] || {
    printf '%s\n' "$output" >&3
    false
  }
  [[ "$output" == *"Graphiti Memory MCP handshake and tool enumeration verified"* ]]
  [[ "$output" == *"AI Writers Workshop MCP handshake and tool enumeration verified"* ]]
}

@test "11.3 a non-interactive no-flag install declines and omits every optional component" {
  run env HOME="$HOME" PATH="${NF_TEST_BIN}:${PATH}" \
    NF_OPENCODE="${NF_TEST_BIN}/opencode" NF_TEST_SETUP="$NF_TEST_SETUP" \
    NF_TEST_VALIDATOR="${NF_TEST_BIN}/novel-forge-validator" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      preflight() { :; }
      install_system_deps() { :; }
      install_validator() {
        mkdir -p "$(dirname "$NF_VALIDATOR_BIN")"
        cp "$NF_TEST_VALIDATOR" "$NF_VALIDATOR_BIN"
        chmod +x "$NF_VALIDATOR_BIN"
      }
      install_services() { :; }
      nf_verify_managed_services() { return 0; }
      finish() { :; }

      main
      [[ ! -e "$NF_GRAPHITI_DIR" ]]
      [[ ! -e "$NF_WRITERS_WORKSHOP_DIR" ]]
      [[ "$(jq ".mcp | length" "$NF_NOVELS_DIR/opencode.json")" -eq 0 ]]
    '

  [ "$status" -eq 0 ] || {
    printf '%s\n' "$output" >&3
    false
  }
  [[ "$output" == *"Graphiti Memory MCP declined (non-interactive install; use --with-graphiti to select it)."* ]]
  [[ "$output" == *"AI Writers Workshop MCP declined (non-interactive install; use --with-ai-writers-workshop to select it)."* ]]
}

@test "11.4 the real upgrade migration removes all Mem0 state and rebinds FalkorDB with both changes reported" {
  nf_load_upgrade_libs
  source "${NF_REPO_ROOT}/pins.env"
  local docker_log="${NF_TEST_TMP}/docker.log"
  mkdir -p "${HOME}/.local/bin" "${HOME}/.config/novel-forge" "$NF_NOVELS_DIR"
  touch "${HOME}/.local/bin/mem0-mcp-server"
  printf '%s\n' 'MEM0_API_KEY=secret' 'KEEP=yes' > "$NF_SHELL_CONFIG"
  printf '%s\n' 'MEM0_API_KEY=secret' > "${HOME}/.config/novel-forge/env"
  printf '%s\n' '{"mcp":{"mem0":{"enabled":true},"author-server":{"enabled":true}}}' \
    > "${NF_NOVELS_DIR}/opencode.json"

  docker() {
    printf '%s\n' "$*" >> "$docker_log"
    case "$*" in
      "ps -aq --filter label="*) ;;
      "ps -aq --filter name=^/falkordb$") printf '%s\n' legacy-id ;;
      "run -d "*) printf '%s\n' replacement-id ;;
      *HostIp*) printf '%s\n' 0.0.0.0 ;;
      inspect*com.novel-forge.component*) printf '%s\n' '<no value>' ;;
      *'.Type'*) printf '%s\n' volume ;;
      *Mounts*'.Name'*) printf '%s\n' legacy-data-volume ;;
      *'.Source'*) printf '%s\n' /var/lib/docker/volumes/legacy-data-volume/_data ;;
      "inspect --format {{.Name}} legacy-id") printf '%s\n' /falkordb ;;
      "ps --filter id=replacement-id --format {{.ID}}") printf '%s\n' replacement-id ;;
    esac
  }
  NF_MIGRATIONS=("0.5.0:migrate_0_5_0_trim_mcp_provisioning")

  run run_migrations 0.4.0

  [ "$status" -eq 0 ] || {
    printf '%s\n' "$output" >&3
    printf '%s\n' 'Docker calls:' >&3
    while IFS= read -r call; do printf '  %s\n' "$call" >&3; done < "$docker_log"
    false
  }
  [ ! -e "${HOME}/.local/bin/mem0-mcp-server" ]
  ! grep -q MEM0_API_KEY "$NF_SHELL_CONFIG"
  ! grep -q MEM0_API_KEY "${HOME}/.config/novel-forge/env"
  [ "$(jq -r '.mcp | has("mem0")' "${NF_NOVELS_DIR}/opencode.json")" = false ]
  [ "$(jq -r '.mcp | has("author-server")' "${NF_NOVELS_DIR}/opencode.json")" = true ]
  grep -q -- '-p 127.0.0.1:6379:6379' "$docker_log"
  [[ "$output" == *"Removed Mem0 binary, configuration, and stored credential because nothing in Novel Forge called it."* ]]
  [[ "$output" == *"Rebound FalkorDB to loopback. Remote access is no longer possible"* ]]
}

@test "11.5 the installer publishes FalkorDB on loopback and the pinned service refuses the host non-loopback address" {
  run env HOME="$HOME" NF_TEST_SETUP="$NF_TEST_SETUP" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    docker() { printf "%s\n" "$*"; }
    create_falkordb_action
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"-p 127.0.0.1:6379:6379"* ]]
  [[ "$output" != *" -p 6379:6379"* ]]

  command -v docker > /dev/null 2>&1 || skip "Docker is unavailable"
  docker info > /dev/null 2>&1 || skip "Docker daemon is unavailable"
  local non_loopback
  non_loopback="$(hostname -I | tr ' ' '\n' | awk '$1 !~ /^127[.]/ && $1 != "" { print; exit }')"
  [ -n "$non_loopback" ] || skip "the machine has no non-loopback address"

  run env NF_REPO_ROOT="$NF_REPO_ROOT" NF_TEST_IP="$non_loopback" bash -c '
    set -euo pipefail
    source "$NF_REPO_ROOT/pins.env"
    source "$NF_REPO_ROOT/lib/platform.sh"
    container="novel-forge-mcp-verification-$$"
    cleanup() { docker rm -f "$container" > /dev/null 2>&1 || true; }
    wait_until_ready() {
      until docker exec "$1" redis-cli ping > /dev/null 2>&1; do :; done
    }
    connect_to_port() {
      exec 3<>"/dev/tcp/${1}/${2}"
    }
    trap cleanup EXIT

    docker run -d --name "$container" --label com.novel-forge.verification=remote-refusal \
      -p 127.0.0.1::6379 "$NF_FALKORDB_IMAGE" > /dev/null
    nf_run_with_timeout 30 wait_until_ready "$container"
    binding="$(docker port "$container" 6379/tcp)"
    case "$binding" in 127.0.0.1:*) ;; *) printf "unexpected binding: %s\n" "$binding" >&2; exit 1 ;; esac
    port="${binding##*:}"
    nf_run_with_timeout 3 connect_to_port 127.0.0.1 "$port"
    if nf_run_with_timeout 3 connect_to_port "$NF_TEST_IP" "$port"; then
      printf "non-loopback connection unexpectedly succeeded\n" >&2
      exit 1
    fi
    printf "loopback=%s non-loopback-refused=%s:%s\n" "$binding" "$NF_TEST_IP" "$port"
  '

  [ "$status" -eq 0 ] || {
    printf '%s\n' "$output" >&3
    false
  }
  [[ "$output" == *"non-loopback-refused=${non_loopback}:"* ]]
}

@test "11.6 dependent skill files contain the degraded and anti-fabrication instructions; model obedience is not tested" {
  local skill
  for skill in \
    "${NF_REPO_ROOT}/templates/skills/story-memory/SKILL.md" \
    "${NF_REPO_ROOT}/templates/skills/narrative-workshop/SKILL.md"; do
    run awk '
      /^## Degraded Behavio[u]?r$/ { in_section=1; named=1; next }
      in_section && /^## / { in_section=0 }
      in_section && /(unavailable|could not be performed)/ { unavailable=1 }
      in_section && /(Continue|continue).*(files|review|editorial task)/ { reduced=1 }
      in_section && /(Never|never).*(own knowledge)/ { anti_fabrication=1 }
      END { exit !(named && unavailable && reduced && anti_fabrication) }
    ' "$skill"
    [ "$status" -eq 0 ] || {
      printf 'missing degraded instruction contract in %s\n' "$skill" >&3
      false
    }
  done
}

@test "11.7 orphan and scoping checks pass the repository and reject their respective fixtures" {
  run bash "$NF_TEST_CHECK" all
  [ "$status" -eq 0 ]

  run bash "$NF_TEST_CHECK" inventory \
    "${NF_REPO_ROOT}/tests/fixtures/mcp-components/caller-less.conf" \
    "${NF_REPO_ROOT}/tests/fixtures/mcp-components"
  [ "$status" -ne 0 ]
  [[ "$output" == *"orphaned provisioned component: invented-server"* ]]

  run bash "$NF_TEST_CHECK" scopes \
    "${NF_REPO_ROOT}/tests/fixtures/mcp-components" "scope-less.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"scope-less.md:1: scoped-store example omits group_id/group_ids"* ]]
}

@test "11.8 README limitations have complete semantic parity with both installer prompts" {
  extract_limitations() {
    awk '
      /experimental reference implementation/ && /no authentication/ && /no authorization/ && /no prompt-injection protection/ {
        print "graphiti|experimental|no-authentication|no-authorization|no-prompt-injection-protection"
      }
      /public maintenance is not established/ {
        print "ai-writers-workshop|public-maintenance-not-established"
      }
    ' "$1"
  }
  local expected setup_claims readme_claims
  expected=$'graphiti|experimental|no-authentication|no-authorization|no-prompt-injection-protection\nai-writers-workshop|public-maintenance-not-established'

  setup_claims="$(extract_limitations "${NF_REPO_ROOT}/setup.sh")"
  readme_claims="$(extract_limitations "${NF_REPO_ROOT}/README.md")"

  [ "$setup_claims" = "$expected" ]
  [ "$readme_claims" = "$expected" ]
  [ "$readme_claims" = "$setup_claims" ]
}
