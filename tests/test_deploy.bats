#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  nf_load_deploy_lib

  NF_PAYLOAD="${NF_REPO_ROOT}/templates"
  NF_TARGET="${HOME}/novels"
  mkdir -p "$NF_TARGET"
}

teardown() {
  nf_sandbox_teardown
}

repo_skill_count() {
  find "${NF_REPO_ROOT}/templates/skills" -mindepth 1 -maxdepth 1 -type d | wc -l
}

deployed_skill_count() {
  find "${NF_TARGET}/.opencode/skills" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l
}

@test "every skill in the payload is deployed" {
  run nf_deploy_skills "$NF_PAYLOAD" "$NF_TARGET"
  [ "$status" -eq 0 ]
  [ "$(deployed_skill_count)" -eq "$(repo_skill_count)" ]
}

@test "the three skills the old installer skipped are deployed" {
  nf_deploy_skills "$NF_PAYLOAD" "$NF_TARGET"

  [ -f "${NF_TARGET}/.opencode/skills/story-memory/SKILL.md" ]
  [ -f "${NF_TARGET}/.opencode/skills/narrative-workshop/SKILL.md" ]
  [ -f "${NF_TARGET}/.opencode/skills/chapter-review/SKILL.md" ]
}

@test "editorial payload deploys the local narrative reference and records it" {
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_TARGET" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_deploy_reset
      nf_deploy_editorial_payload > /dev/null
    '

  [ "$status" -eq 0 ]
  local relative=".opencode/references/narrative-patterns.md"
  [ -f "${NF_TARGET}/${relative}" ]
  [ "$(nf_manifest_lookup "$NF_TARGET" "$relative")" = "$(nf_sha256 "${NF_TARGET}/${relative}")" ]
}

@test "repair inventory detects a deleted narrative reference" {
  env HOME="$HOME" NF_NOVELS_DIR="$NF_TARGET" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_deploy_reset
      nf_deploy_editorial_payload > /dev/null
      nf_deploy_repository_scaffolding > /dev/null
      printf "%s\n" "{}" > "$NF_NOVELS_DIR/opencode.json"
    '
  rm "${NF_TARGET}/.opencode/references/narrative-patterns.md"

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_TARGET" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_repository_framework_needs_repair
    '

  [ "$status" -eq 0 ]
}

@test "local narrative reference is offline, attributed, and backed up before replacement" {
  env HOME="$HOME" NF_NOVELS_DIR="$NF_TARGET" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_deploy_reset
      nf_deploy_editorial_payload > /dev/null
    '

  local reference="${NF_TARGET}/.opencode/references/narrative-patterns.md"
  [ ! -e "${NF_TARGET}/opencode.json" ]
  grep -Fq 'https://github.com/angrysky56/ai_writers_workshop' "$reference"
  grep -Fq 'c160a299706dd0cd1dc9ae114b97aba905e9261d' "$reference"
  grep -Fq 'Copyright (c) 2025 Tyler Blaine Hall' "$reference"
  grep -Fq 'Permission is hereby granted, free of charge' "$reference"
  grep -Fq 'OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE' "$reference"
  ! grep -q 'MCP\|https://' "${NF_TARGET}/.opencode/skills/narrative-workshop/SKILL.md"

  printf '\nauthor note\n' >> "$reference"
  env HOME="$HOME" NF_NOVELS_DIR="$NF_TARGET" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_deploy_reset
      nf_deploy_editorial_payload > /dev/null
    '

  grep -rl 'author note' "${NF_TARGET}/.novel-forge/backups" > /dev/null
  ! grep -q 'author note' "$reference"
}

@test "a newly added skill deploys without changing deployment code" {
  local extra="${HOME}/payload"
  cp -r "$NF_PAYLOAD" "$extra"
  mkdir -p "${extra}/skills/invented-skill"
  printf -- '---\nname: invented-skill\ndescription: test\n---\n' > "${extra}/skills/invented-skill/SKILL.md"

  run nf_deploy_skills "$extra" "$NF_TARGET"
  [ "$status" -eq 0 ]
  [ -f "${NF_TARGET}/.opencode/skills/invented-skill/SKILL.md" ]
}

@test "a skill directory without a SKILL.md fails deployment by name" {
  local extra="${HOME}/payload"
  cp -r "$NF_PAYLOAD" "$extra"
  mkdir -p "${extra}/skills/empty-skill"

  run nf_deploy_skills "$extra" "$NF_TARGET"
  [ "$status" -ne 0 ]
  [[ "$output" == *"empty-skill"* ]]
}

@test "contributor tooling is not part of the payload" {
  nf_deploy_skills "$NF_PAYLOAD" "$NF_TARGET"
  [ ! -e "${NF_TARGET}/.opencode/skills/openspec-propose" ]
  [ ! -e "${NF_TARGET}/.opencode/skills/openspec-apply-change" ]
}

@test "deployment records a checksum for every file it writes" {
  nf_deploy_file "${NF_PAYLOAD}/AGENTS.md" "$NF_TARGET" "AGENTS.md"

  local manifest
  manifest="$(nf_manifest_path "$NF_TARGET")"
  [ -f "$manifest" ]
  run grep -c ' AGENTS.md$' "$manifest"
  [ "$output" = "1" ]
  [ "$(nf_manifest_lookup "$NF_TARGET" AGENTS.md)" = "$(nf_sha256 "${NF_TARGET}/AGENTS.md")" ]
}

@test "repository scaffolding records checksums for gitignore and every template" {
  run env HOME="$HOME" NF_NOVELS_DIR="$NF_TARGET" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_deploy_reset
      nf_deploy_repository_scaffolding
    '

  [ "$status" -eq 0 ]
  [ -n "$(nf_manifest_lookup "$NF_TARGET" .gitignore)" ]
  local tmpl rel
  for tmpl in "${NF_PAYLOAD}"/*.tmpl; do
    rel=".novel-forge/templates/$(basename "$tmpl")"
    [ "$(nf_manifest_lookup "$NF_TARGET" "$rel")" = "$(nf_sha256 "${NF_TARGET}/${rel}")" ]
  done
}

@test "repository scaffolding backs up author edits before replacing them" {
  env HOME="$HOME" NF_NOVELS_DIR="$NF_TARGET" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_deploy_repository_scaffolding
    '
  printf '\nauthor gitignore rule\n' >> "${NF_TARGET}/.gitignore"
  printf '\nauthor template rule\n' >> "${NF_TARGET}/.novel-forge/templates/SERIES.yaml.tmpl"

  run env HOME="$HOME" NF_NOVELS_DIR="$NF_TARGET" NF_INSTALL_MARKER="$NF_INSTALL_MARKER" \
    NF_TEST_SETUP="${NF_REPO_ROOT}/setup.sh" bash -c '
      set --
      source "$NF_TEST_SETUP" > /dev/null
      nf_deploy_reset
      nf_deploy_repository_scaffolding
    '

  [ "$status" -eq 0 ]
  grep -rl 'author gitignore rule' "${NF_TARGET}/.novel-forge/backups" > /dev/null
  grep -rl 'author template rule' "${NF_TARGET}/.novel-forge/backups" > /dev/null
  ! grep -q 'author gitignore rule' "${NF_TARGET}/.gitignore"
  ! grep -q 'author template rule' "${NF_TARGET}/.novel-forge/templates/SERIES.yaml.tmpl"
}

@test "redeploying the same file writes nothing and backs up nothing" {
  nf_deploy_file "${NF_PAYLOAD}/AGENTS.md" "$NF_TARGET" "AGENTS.md"
  nf_deploy_reset
  nf_deploy_file "${NF_PAYLOAD}/AGENTS.md" "$NF_TARGET" "AGENTS.md"

  [ "$NF_DEPLOY_WRITTEN" -eq 0 ]
  [ "$NF_DEPLOY_UNCHANGED" -eq 1 ]
  [ "${#NF_DEPLOY_BACKED_UP[@]}" -eq 0 ]
  [ ! -d "${NF_TARGET}/.novel-forge/backups" ]
}

@test "an author-modified file is preserved before replacement" {
  nf_deploy_file "${NF_PAYLOAD}/AGENTS.md" "$NF_TARGET" "AGENTS.md"
  printf '\nMy own rule.\n' >> "${NF_TARGET}/AGENTS.md"

  nf_deploy_reset
  nf_deploy_file "${NF_PAYLOAD}/AGENTS.md" "$NF_TARGET" "AGENTS.md"

  [ "${#NF_DEPLOY_BACKED_UP[@]}" -eq 1 ]
  [[ "${NF_DEPLOY_BACKED_UP[0]}" == AGENTS.md\ -\>\ * ]]

  local backup
  backup="$(find "${NF_TARGET}/.novel-forge/backups" -name 'AGENTS.md.*.bak' | head -1)"
  grep -q 'My own rule.' "$backup"
  ! grep -q 'My own rule.' "${NF_TARGET}/AGENTS.md"
}

@test "two upgrades over a modified file produce two distinct backups" {
  nf_deploy_file "${NF_PAYLOAD}/AGENTS.md" "$NF_TARGET" "AGENTS.md"

  printf '\nFirst edit.\n' >> "${NF_TARGET}/AGENTS.md"
  nf_deploy_file "${NF_PAYLOAD}/AGENTS.md" "$NF_TARGET" "AGENTS.md"

  printf '\nSecond edit.\n' >> "${NF_TARGET}/AGENTS.md"
  nf_deploy_file "${NF_PAYLOAD}/AGENTS.md" "$NF_TARGET" "AGENTS.md"

  [ "$(find "${NF_TARGET}/.novel-forge/backups" -name 'AGENTS.md.*.bak' | wc -l)" -eq 2 ]
  run grep -rl 'First edit.' "${NF_TARGET}/.novel-forge/backups"
  [ -n "$output" ]
  run grep -rl 'Second edit.' "${NF_TARGET}/.novel-forge/backups"
  [ -n "$output" ]
}

@test "a file predating the manifest is treated as modified" {
  mkdir -p "$NF_TARGET"
  printf 'hand written\n' > "${NF_TARGET}/AGENTS.md"

  nf_deploy_reset
  nf_deploy_file "${NF_PAYLOAD}/AGENTS.md" "$NF_TARGET" "AGENTS.md"

  [ "${#NF_DEPLOY_BACKED_UP[@]}" -eq 1 ]
  run grep -rl 'hand written' "${NF_TARGET}/.novel-forge/backups"
  [ -n "$output" ]
}

@test "deployment fails loudly when a payload file is missing" {
  run nf_deploy_file "${NF_PAYLOAD}/does-not-exist.md" "$NF_TARGET" "x.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"does-not-exist.md"* ]]
}

@test "an author entry in the project configuration survives deployment" {
  cat > "${NF_TARGET}/opencode.json" <<'JSON'
{
  "$schema": "https://opencode.ai/config.json",
  "theme": "my-theme",
  "mcp": {
    "graphiti-memory": { "type": "local", "command": ["old"], "enabled": true },
    "my-own-server": { "type": "local", "command": ["mine"], "enabled": true }
  }
}
JSON

  cat > "${HOME}/generated.json" <<'JSON'
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "graphiti-memory": { "type": "local", "command": ["new"], "enabled": true }
  }
}
JSON

  run nf_deploy_config "${HOME}/generated.json" "$NF_TARGET" "opencode.json"
  [ "$status" -eq 0 ]

  [ "$(jq -r '.theme' "${NF_TARGET}/opencode.json")" = "my-theme" ]
  [ "$(jq -r '.mcp["my-own-server"].command[0]' "${NF_TARGET}/opencode.json")" = "mine" ]
  [ "$(jq -r '.mcp["graphiti-memory"].command[0]' "${NF_TARGET}/opencode.json")" = "new" ]
}

@test "an unparseable configuration is backed up and replaced" {
  printf 'this is not json\n' > "${NF_TARGET}/opencode.json"
  printf '{ "mcp": {} }\n' > "${HOME}/generated.json"

  nf_deploy_reset
  nf_deploy_config "${HOME}/generated.json" "$NF_TARGET" "opencode.json"

  [ "${#NF_DEPLOY_BACKED_UP[@]}" -eq 1 ]
  [[ "${NF_DEPLOY_BACKED_UP[0]}" == *"could not be merged"* ]]
  run grep -rl 'this is not json' "${NF_TARGET}/.novel-forge/backups"
  [ -n "$output" ]
  jq -e . "${NF_TARGET}/opencode.json" > /dev/null
}

@test "a configuration already matching the merge result is left alone" {
  printf '{ "mcp": {} }\n' > "${HOME}/generated.json"
  nf_deploy_config "${HOME}/generated.json" "$NF_TARGET" "opencode.json"
  local first_sum
  first_sum="$(nf_sha256 "${NF_TARGET}/opencode.json")"

  nf_deploy_reset
  nf_deploy_config "${HOME}/generated.json" "$NF_TARGET" "opencode.json"

  [ "$(nf_sha256 "${NF_TARGET}/opencode.json")" = "$first_sum" ]
  [ "$NF_DEPLOY_WRITTEN" -eq 0 ]
  [ "$NF_DEPLOY_UNCHANGED" -eq 1 ]
  [ "${#NF_DEPLOY_BACKED_UP[@]}" -eq 0 ]
}

@test "author permissions survive while framework permissions are replaced in boundary order" {
  cat > "${NF_TARGET}/opencode.json" <<'JSON'
{
  "permissions": [
    {"action":"shell","resource":"*","effect":"allow"},
    {"action":"edit","resource":"retired/canon/*","effect":"deny"},
    {"action":"read","resource":"author-notes/*","effect":"allow"},
    {"action":"shell","resource":"git commit","effect":"deny"}
  ],
  "mcp": {}
}
JSON
  cat > "${HOME}/generated.json" <<'JSON'
{
  "permissions": [
    {"action":"read","resource":"series/canon/*","effect":"allow"},
    {"action":"edit","resource":"series/canon/*","effect":"deny"},
    {"action":"shell","resource":"git commit","effect":"deny"},
    {"action":"shell","resource":"git commit *","effect":"deny"},
    {"action":"shell","resource":"git -C * commit *","effect":"deny"}
  ],
  "mcp": {}
}
JSON

  nf_deploy_config "${HOME}/generated.json" "$NF_TARGET" "opencode.json"

  jq -e '
    .permissions == [
      {"action":"shell","resource":"*","effect":"allow"},
      {"action":"read","resource":"author-notes/*","effect":"allow"},
      {"action":"read","resource":"series/canon/*","effect":"allow"},
      {"action":"edit","resource":"series/canon/*","effect":"deny"},
      {"action":"shell","resource":"git commit","effect":"deny"},
      {"action":"shell","resource":"git commit *","effect":"deny"},
      {"action":"shell","resource":"git -C * commit *","effect":"deny"}
    ]
  ' "${NF_TARGET}/opencode.json" > /dev/null
}

@test "merging configurations without a schema does not invent a null schema" {
  printf '%s\n' '{"theme":"author","mcp":{}}' > "${NF_TARGET}/opencode.json"
  printf '%s\n' '{"mcp":{},"permissions":[]}' > "${HOME}/generated.json"

  nf_deploy_config "${HOME}/generated.json" "$NF_TARGET" "opencode.json"

  jq -e 'has("$schema") | not' "${NF_TARGET}/opencode.json" > /dev/null
  [ "$(jq -r '.theme' "${NF_TARGET}/opencode.json")" = "author" ]
}

@test "the summary names every preserved file and says changes were dropped" {
  nf_deploy_file "${NF_PAYLOAD}/AGENTS.md" "$NF_TARGET" "AGENTS.md"
  printf '\nmine\n' >> "${NF_TARGET}/AGENTS.md"
  nf_deploy_reset
  nf_deploy_file "${NF_PAYLOAD}/AGENTS.md" "$NF_TARGET" "AGENTS.md"

  run nf_deploy_summary
  [[ "$output" == *"AGENTS.md"* ]]
  [[ "$output" == *"NOT carried forward"* ]]
}
