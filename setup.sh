#!/usr/bin/env bash
# setup.sh — Novel Forge bootstrap installer
#
# This script sets up everything a non-technical novel author needs:
#   1. System dependencies (Docker, pandoc, unzip, file watcher, notifications)
#   2. Optional FalkorDB + Graphiti knowledge graph
#   3. Optional uv (Graphiti's Python package manager)
#   4. Optional MCP server (Graphiti)
#   5. API keys (OpenAI, when Graphiti is selected)
#   6. Git repository for the author's novels
#   7. OpenCode configuration (opencode.json, AGENTS.md, skills, templates)
#   8. Background services (watcher daemon + OpenCode web server)
#
# Usage: bash setup.sh [--novels-dir ~/my-novels] [--port 4096]
#
# Prerequisites: OpenCode must already be installed.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NF_PAYLOAD_DIR="${SCRIPT_DIR}/templates"
NF_COMPONENT_INVENTORY="${SCRIPT_DIR}/mcp-components.conf"
# shellcheck source=pins.env
source "${SCRIPT_DIR}/pins.env"
source "${SCRIPT_DIR}/lib/platform.sh"
source "${SCRIPT_DIR}/lib/notify.sh"
source "${SCRIPT_DIR}/lib/secrets.sh"
source "${SCRIPT_DIR}/lib/secret_validation.sh"
source "${SCRIPT_DIR}/lib/verification.sh"
source "${SCRIPT_DIR}/lib/intake.sh"
source "${SCRIPT_DIR}/lib/deploy.sh"
source "${SCRIPT_DIR}/lib/version.sh"
source "${SCRIPT_DIR}/lib/migrations.sh"
source "${SCRIPT_DIR}/lib/lifecycle.sh"
source "${SCRIPT_DIR}/lib/metadata.sh"
source "${SCRIPT_DIR}/lib/service_account.sh"

# ─── Configuration ──────────────────────────────────────────────────────────

NF_NOVELS_DIR="${NF_NOVELS_DIR:-${HOME}/novels}"
NF_OPENCODE_PORT="${NF_OPENCODE_PORT:-4096}"
NF_DROPZONE="${NF_DROPZONE:-${HOME}/DropZone}"
NF_NOVELS_DIR_EXPLICIT=false
NF_ACTION=auto
NF_WITH_GRAPHITI=false
NF_WITH_GRAPHITI_EXPLICIT=false
NF_REMOVE_NOVELS=false
NF_GRAPHITI_INSTALL_STATE=declined
NF_GRAPHITI_CREDENTIAL_STATE=missing
NF_GRAPHITI_CREATED=false
NF_GRAPHITI_OWNER_TOKEN=""

# ─── Service Topology (enforce-canon-os-boundary Task Group 3) ─────────────
#
# Where the system-level managed OpenCode unit lives, as opposed to
# NF_SERVICE_DIR (lib/platform.sh), which stays the per-user directory the
# watcher unit still uses (the watcher is not converted by this change; see
# lib/watcher.sh's own file header). NF_HEALTH_STATUS_DIR/_HEARTBEAT_FILE/
# _LOG_FILE intentionally duplicate lib/health_probe.sh's own defaults
# rather than sourcing that file: health_probe.sh is an executable entry
# point in the shape of lib/watcher.sh, with its own SCRIPT_DIR self-
# reference, and sourcing it here would silently overwrite setup.sh's own
# SCRIPT_DIR (the repo checkout root every other `source` and `cp` in this
# file depends on) with health_probe.sh's own (its deployed directory). Both
# definitions are overridable by the identical environment variable, so a
# test overriding one overrides the other identically.
if [[ "$NF_SERVICE_MANAGER" == "systemd" ]]; then
  NF_OPENCODE_SERVICE_DIR="/etc/systemd/system"
else
  NF_OPENCODE_SERVICE_DIR="/Library/LaunchDaemons"
fi
NF_HEALTH_STATUS_DIR="${NF_HEALTH_STATUS_DIR:-/var/log/novel-forge-agent}"
NF_HEALTH_HEARTBEAT_FILE="${NF_HEALTH_HEARTBEAT_FILE:-${NF_HEALTH_STATUS_DIR}/heartbeat}"
NF_HEALTH_LOG_FILE="${NF_HEALTH_LOG_FILE:-${NF_HEALTH_STATUS_DIR}/opencode.log}"

nf_component_classification() {
  local wanted="$1"
  local component classification rest

  while IFS='|' read -r component classification rest; do
    if [[ "$component" == "$wanted" ]]; then
      printf '%s\n' "$classification"
      return 0
    fi
  done < "${NF_COMPONENT_INVENTORY}"

  return 1
}

usage() {
  echo "Usage: bash setup.sh [OPTIONS]"
  echo ""
  echo "Without an action flag, setup detects what is already installed and"
  echo "chooses between a fresh install, an upgrade, and a repair."
  echo ""
  echo "Actions:"
  echo "  --status           Report the detected install state and exit. Changes nothing."
  echo "  --upgrade          Migrate an existing installation to this version."
  echo "  --repair           Re-run install steps for a damaged or incomplete installation."
  echo "  --verify           Run service and review diagnostics without installing."
  echo "  --uninstall        Remove Novel Forge services and tooling after confirmation."
  echo ""
  echo "Options:"
  echo "  --novels-dir DIR   Where to create/use your novels repo (default: ~/novels)"
  echo "  --port PORT        OpenCode web server port (default: 4096)"
  echo "  --dropzone DIR     Where to drop zip files (default: ~/DropZone)"
  echo "  --with-graphiti    Install the experimental Graphiti memory component"
  echo "  --remove-novels    With --uninstall, also remove the novels repository"
  echo "  --help, -h         Show this help message"
  echo ""
  echo "Installations made before version markers existed are found at the default"
  echo "novels directory. Pass --novels-dir if yours lives somewhere else."
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --novels-dir)
      NF_NOVELS_DIR="$2"
      NF_NOVELS_DIR_EXPLICIT=true
      shift 2
      ;;
    --port)
      NF_OPENCODE_PORT="$2"
      shift 2
      ;;
    --dropzone)
      NF_DROPZONE="$2"
      shift 2
      ;;
    --with-graphiti)
      NF_WITH_GRAPHITI=true
      NF_WITH_GRAPHITI_EXPLICIT=true
      shift
      ;;
    --status)
      NF_ACTION=status
      shift
      ;;
    --upgrade)
      NF_ACTION=upgrade
      shift
      ;;
    --repair)
      NF_ACTION=repair
      shift
      ;;
    --verify)
      NF_ACTION=verify
      shift
      ;;
    --uninstall)
      NF_ACTION=uninstall
      shift
      ;;
    --remove-novels)
      NF_REMOVE_NOVELS=true
      shift
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      log_error "Unknown option: $1"
      exit 1
      ;;
  esac
done

# Paths derived from the novels directory are recomputed here because the
# flags above can change it after platform.sh set its defaults.
nf_resolve_paths

# Intake reads archive contents with "unzip -Z1" and "unzip -Zt" before
# extracting anything. Minimal unzip builds (busybox, some p7zip wrappers)
# accept the name but omit the zipinfo subsystem those flags depend on, so the
# presence of the binary is not enough to trust the safety checks.
verify_unzip_listing() {
  local listing

  # Captured rather than piped into grep. Under pipefail a matching `grep -q`
  # exits first, unzip takes SIGPIPE, and the pipeline returns 141, which
  # rejected working unzip builds at random.
  listing="$(unzip -Z 2>&1 || true)"

  case "$listing" in
    *[Zz]ip[Ii]nfo*) return 0 ;;
  esac

  log_error "This unzip build does not provide zipinfo (unzip -Z)."
  log_error "Novel Forge inspects archives before extracting them and cannot"
  log_error "do that safely without it. Install Info-ZIP unzip and re-run setup."
  exit 1
}

preflight_version() {
  local component="$1" found="$2" required="$3" next_step="$4"

  if [[ -z "$found" ]]; then
    log_error "Could not determine the ${component} version."
    log_error "$next_step"
    return 1
  fi
  if ! nf_version_at_least "$found" "$required"; then
    log_error "${component} ${found} is below the required version ${required}."
    log_error "$next_step"
    return 1
  fi
  log_ok "${component} ${found} (minimum ${required})"
}

preflight_installable_tool() {
  local component="$1" command="$2" package="$3"

  if command -v "$command" > /dev/null 2>&1; then
    log_ok "${component} found at $(command -v "$command")"
    return 0
  fi

  case "${NF_PKG_MANAGER}" in
    apt | dnf | pacman | brew)
      log_info "${component} is missing; ${NF_PKG_MANAGER} will install package ${package}."
      ;;
    *)
      log_error "${component} is required but is not installed."
      log_error "Install ${package} with apt, dnf, pacman, or Homebrew, then re-run setup."
      return 1
      ;;
  esac
}

run_preflight_checks() {
  local bash_version opencode_version git_version curl_version

  bash_version="$(nf_bash_version)"
  preflight_version "Bash" "$bash_version" "${NF_MIN_BASH_VERSION}" \
    "Install Bash ${NF_MIN_BASH_VERSION} or newer and re-run setup." || return 1

  if [[ "${NF_PKG_MANAGER}" == "unknown" || "${NF_PKG_MANAGER}" == "missing" ]]; then
    log_error "No supported package manager found."
    if [[ "${NF_OS}" == "macos" ]]; then
      log_error "Install Homebrew first: https://brew.sh"
    else
      log_error "Install apt, dnf, or pacman, then re-run setup."
    fi
    return 1
  fi
  log_ok "Package manager: ${NF_PKG_MANAGER}"

  if [[ "${NF_OPENCODE}" == "opencode" ]] && ! command -v opencode > /dev/null 2>&1; then
    log_error "OpenCode is required but was not found."
    log_error "Install OpenCode from https://opencode.ai and re-run setup."
    return 1
  fi
  opencode_version="$(nf_opencode_version)" || {
    log_error "OpenCode at ${NF_OPENCODE} could not be executed."
    log_error "Reinstall OpenCode from https://opencode.ai and re-run setup."
    return 1
  }
  preflight_version "OpenCode" "$opencode_version" "${NF_MIN_OPENCODE_VERSION}" \
    "Upgrade OpenCode from https://opencode.ai and re-run setup." || return 1

  preflight_installable_tool "curl" curl curl || return 1
  if command -v curl > /dev/null 2>&1; then
    curl_version="$(curl --version | nf_extract_version)"
    log_info "Detected curl ${curl_version:-unknown}"
  fi

  preflight_installable_tool "git" git git || return 1
  if command -v git > /dev/null 2>&1; then
    git_version="$(nf_git_version)"
    preflight_version "git" "$git_version" "${NF_MIN_GIT_VERSION}" \
      "Upgrade git with ${NF_PKG_MANAGER} and re-run setup." || return 1
  fi

  preflight_review_provider || return 1
}

preflight_review_provider() {
  local state=0

  nf_review_provider_configured || state=$?
  case $state in
    0)
      log_ok "OpenCode has at least one provider credential"
      ;;
    1)
      log_error "OpenCode has no provider credentials."
      log_error "Run 'opencode auth login', choose a provider, then re-run setup."
      log_error "Setup proves a chapter can actually be reviewed before it finishes, so"
      log_error "it would stop at that step after installing everything."
      return 1
      ;;
    *)
      log_warn "Could not read OpenCode's credential list."
      log_warn "The review check at the end of setup will settle it."
      ;;
  esac
}

# ─── Pre-flight Checks ─────────────────────────────────────────────────────

preflight() {
  echo ""
  echo "╔══════════════════════════════════════════════╗"
  echo "║         Novel Forge — Setup Wizard           ║"
  echo "╚══════════════════════════════════════════════╝"
  echo ""
  log_info "Operating system: ${NF_OS}"
  log_info "Package manager:  ${NF_PKG_MANAGER}"
  log_info "Novels directory: ${NF_NOVELS_DIR}"
  log_info "DropZone:         ${NF_DROPZONE}"
  log_info "OpenCode port:    ${NF_OPENCODE_PORT}"
  echo ""

  run_preflight_checks || return 1

  echo ""
  if ! prompt_yes_no "Ready to install Novel Forge?"; then
    log_info "Setup cancelled."
    exit 0
  fi
  echo ""
}

offer_optional_component() {
  local component="$1"
  local title="$2"
  local provides="$3"
  local requires="$4"
  local limitation="$5"
  local result_var="$6"
  local classification

  classification="$(nf_component_classification "$component")" || {
    log_error "${component} is absent from ${NF_COMPONENT_INVENTORY}."
    return 1
  }
  if [[ "$classification" != optional ]]; then
    log_error "${component} is classified as ${classification}, not optional."
    return 1
  fi

  echo ""
  log_info "Optional component: ${title}"
  log_info "Provides: ${provides}"
  log_info "Requires: ${requires}"
  log_warn "Limitation: ${limitation}"
  if prompt_yes_no "Install ${title}?" n; then
    printf -v "$result_var" '%s' true
  else
    printf -v "$result_var" '%s' false
  fi
}

resolve_optional_components() {
  if [[ -d "${NF_GRAPHITI_DIR}" ]]; then
    NF_WITH_GRAPHITI=true
    log_info "Keeping the existing Graphiti Memory MCP installation."
  elif [[ "$NF_WITH_GRAPHITI" != true ]]; then
    if [[ -t 0 ]]; then
      offer_optional_component \
        graphiti-memory \
        "Graphiti Memory MCP" \
        "cross-session editorial memory containing imported manuscript content" \
        "Docker, FalkorDB, uv, and an OpenAI API key" \
        "upstream documents this as an experimental reference implementation with no authentication, no authorization, and no prompt-injection protection" \
        NF_WITH_GRAPHITI || return 1
    else
      log_info "Graphiti Memory MCP declined (non-interactive install; use --with-graphiti to select it)."
    fi
  fi

}

restore_optional_component_selection() {
  local recorded

  if [[ "$NF_WITH_GRAPHITI_EXPLICIT" != true ]]; then
    if recorded="$(marker_get with_graphiti)"; then
      NF_WITH_GRAPHITI="$recorded"
    elif marker_get owned_graphiti_dir > /dev/null; then
      NF_WITH_GRAPHITI=true
    fi
  fi
}

# ─── Step 1: System Dependencies ───────────────────────────────────────────

install_package_action() {
  local command="$1" package="$2"
  command -v "$command" > /dev/null 2>&1 || pkg_install "$package"
}

check_command_component() {
  local component="$1" command="$2" next_step="$3"

  if ! command -v "$command" > /dev/null 2>&1; then
    log_error "${component} is still missing after installation."
    log_error "$next_step"
    return 1
  fi
}

install_system_dependency() {
  local component="$1" command="$2" package="$3"

  if ! install_package_action "$command" "$package"; then
    log_error "Failed to install ${component}."
    log_error "Install package ${package} with ${NF_PKG_MANAGER}, then re-run setup."
    return 1
  fi
  check_command_component "$component" "$command" \
    "Install package ${package} with ${NF_PKG_MANAGER}, then re-run setup." || return 1
  log_ok "${component} installed"
}

install_file_watcher_action() {
  if [[ "${NF_OS}" == "linux" ]]; then
    pkg_install inotify-tools
  else
    pkg_install fswatch
  fi
}

check_file_watcher() {
  if [[ "$(detect_file_watcher)" == "missing" ]]; then
    log_error "The file watcher is still missing after installation."
    log_error "Install inotify-tools on Linux or fswatch on macOS, then re-run setup."
    return 1
  fi
}

install_notifier_action() {
  NF_INSTALL_STRATEGY=""
  if [[ "${NF_OS}" != "linux" ]]; then
    NF_INSTALL_STRATEGY="built-in osascript"
    return 0
  fi
  if pkg_install libnotify-bin; then
    NF_INSTALL_STRATEGY="libnotify-bin"
    return 0
  fi
  log_warn "libnotify-bin installation failed; trying libnotify."
  if pkg_install libnotify; then
    NF_INSTALL_STRATEGY="libnotify"
    return 0
  fi
  log_error "Desktop notification support failed with both package names."
  log_error "Install libnotify-bin (Debian/Ubuntu) or libnotify, then re-run setup."
  return 1
}

check_notifier() {
  if [[ "$(detect_notifier)" == "missing" ]]; then
    log_error "Desktop notifications are unavailable after installation."
    log_error "Install notify-send through libnotify, then re-run setup."
    return 1
  fi
}

install_system_deps() {
  log_info "Step 1/8: Installing system dependencies..."

  install_system_dependency "curl" curl curl || return 1
  install_system_dependency "pandoc" pandoc pandoc || return 1

  install_package_action unzip unzip || {
    log_error "Failed to install unzip."
    log_error "Install Info-ZIP unzip with ${NF_PKG_MANAGER}, then re-run setup."
    return 1
  }
  check_command_component "unzip" unzip \
    "Install Info-ZIP unzip with ${NF_PKG_MANAGER}, then re-run setup." || return 1
  verify_unzip_listing || return 1
  log_ok "unzip installed"

  install_system_dependency "jq" jq jq || return 1
  install_system_dependency "git" git git || return 1

  # setfacl/getfacl carry the whole canon boundary on Linux, and a minimal
  # Ubuntu or Debian netinstall does not ship them. Without this the install
  # creates an OS account and captures a metadata baseline, then dies at the
  # ACL grant reporting an incapable filesystem — blaming the author's disk
  # for a missing package. macOS needs nothing: chmod +a is built in.
  if [[ "${NF_OS}" == "linux" ]]; then
    install_system_dependency "POSIX ACL tools" setfacl acl || return 1
  fi

  if [[ "$(detect_file_watcher)" == "missing" ]]; then
    log_info "Installing file watcher..."
    install_file_watcher_action || {
      log_error "Failed to install the file watcher."
      log_error "Install inotify-tools on Linux or fswatch on macOS, then re-run setup."
      return 1
    }
  fi
  check_file_watcher || return 1
  log_ok "File watcher installed"

  if [[ "$(detect_notifier)" == "missing" ]]; then
    log_info "Installing desktop notification support..."
    install_notifier_action || return 1
    log_info "Desktop notification strategy: ${NF_INSTALL_STRATEGY}"
  fi
  check_notifier || return 1
  log_ok "Desktop notifications available"

  echo ""
}

nf_validator_target() {
  local os arch

  case "${NF_OS}" in
    linux) os=linux ;;
    macos) os=darwin ;;
    *) return 1 ;;
  esac
  case "$(uname -m)" in
    x86_64|amd64) arch=amd64 ;;
    arm64|aarch64) arch=arm64 ;;
    *) return 1 ;;
  esac
  printf '%s-%s\n' "$os" "$arch"
}

nf_validator_checksum() {
  case "$1" in
    darwin-amd64) printf '%s\n' "$NF_VALIDATOR_SHA256_DARWIN_AMD64" ;;
    darwin-arm64) printf '%s\n' "$NF_VALIDATOR_SHA256_DARWIN_ARM64" ;;
    linux-amd64) printf '%s\n' "$NF_VALIDATOR_SHA256_LINUX_AMD64" ;;
    linux-arm64) printf '%s\n' "$NF_VALIDATOR_SHA256_LINUX_ARM64" ;;
    *) return 1 ;;
  esac
}

check_validator_install() {
  local output="${TMPDIR:-/tmp}/novel-forge-validator-check.$$"
  local status=0 version

  [[ -x "$NF_VALIDATOR_BIN" ]] || {
    log_error "The manuscript validator is missing after installation."
    return 1
  }
  version="$($NF_VALIDATOR_BIN --version)" || return 1
  [[ "$version" == "novel-forge-validator ${NF_VALIDATOR_VERSION} "* ]] || {
    log_error "The manuscript validator reported an unexpected version: ${version}"
    return 1
  }

  "$NF_VALIDATOR_BIN" --format json "${SCRIPT_DIR}/validator/testdata/golden-series" > "$output" || status=$?
  if [[ $status -ne 1 ]] || ! jq -e --slurpfile expected \
      "${SCRIPT_DIR}/validator/testdata/golden-series/catalogue.json" \
      '[.findings[] | {rule, path, matched_text, line: .location.start.line}] == $expected[0]' \
      "$output" > /dev/null; then
    rm -f "$output"
    log_error "The manuscript validator did not reproduce its golden corpus."
    return 1
  fi
  rm -f "$output"
  log_ok "Manuscript validator ${NF_VALIDATOR_VERSION} verified against the golden corpus"
}

install_validator() {
  local target filename expected actual temporary url

  target="$(nf_validator_target)" || {
    log_error "No manuscript validator artefact exists for ${NF_OS}/$(uname -m)."
    return 1
  }
  filename="novel-forge-validator-${NF_VALIDATOR_VERSION}-${target}"
  expected="$(nf_validator_checksum "$target")" || return 1
  temporary="${TMPDIR:-/tmp}/${filename}.$$"
  url="${NF_VALIDATOR_ARTIFACT_URL:-${NF_VALIDATOR_RELEASE_BASE}/${filename}}"

  if [[ -n "${NF_VALIDATOR_ARTIFACT_FILE:-}" ]]; then
    cp "$NF_VALIDATOR_ARTIFACT_FILE" "$temporary" || return 1
  elif ! curl -fsSL "$url" -o "$temporary"; then
    rm -f "$temporary"
    log_error "Could not obtain pinned manuscript validator ${NF_VALIDATOR_VERSION}."
    return 1
  fi
  actual="$(nf_sha256 "$temporary")" || {
    rm -f "$temporary"
    return 1
  }
  if [[ "$actual" != "$expected" ]]; then
    rm -f "$temporary"
    log_error "Manuscript validator checksum mismatch for ${filename}."
    return 1
  fi

  mkdir -p "$(dirname "$NF_VALIDATOR_BIN")"
  chmod 755 "$temporary"
  mv "$temporary" "$NF_VALIDATOR_BIN"
  check_validator_install
}

installed_validator_version() {
  local reported

  [[ -x "$NF_VALIDATOR_BIN" ]] || return 1
  reported="$("$NF_VALIDATOR_BIN" --version 2> /dev/null)" || return 1
  printf '%s\n' "$reported" | awk '{ print $2 }'
}

# An upgrade has to carry the pinned validator with it. The promotion gate runs
# this binary, so an installation left on an older one enforces older rules than
# the framework around it believes are in force.
#
# A migration is the wrong mechanism here even though one would work today:
# migrations are keyed to a framework version and run exactly once, while this
# question has to be re-asked on every upgrade, for every future pin change.
refresh_pinned_validator() {
  local installed

  installed="$(installed_validator_version)" || installed=""
  [[ "$installed" != "${NF_VALIDATOR_VERSION}" ]] || return 0

  if [[ -n "$installed" ]]; then
    log_info "Replacing manuscript validator ${installed} with the pinned ${NF_VALIDATOR_VERSION}..."
  else
    log_info "Installing the pinned manuscript validator ${NF_VALIDATOR_VERSION}..."
  fi
  install_validator || return 1
  marker_set "pin_validator" "${NF_VALIDATOR_VERSION}" || return 1
}

# ─── Step 2: Docker & FalkorDB ─────────────────────────────────────────────

install_docker_action() {
  local installer_url

  installer_url="https://raw.githubusercontent.com/docker/docker-install/${NF_DOCKER_INSTALL_REF}/install.sh"
  curl -fsSL "$installer_url" | sudo sh
  sudo usermod -aG docker "$USER"
}

check_docker_installed() {
  check_command_component "Docker" docker \
    "Install Docker from https://docs.docker.com/engine/install/ and re-run setup."
}

start_docker_action() {
  if [[ "${NF_OS}" == "linux" ]]; then
    sudo systemctl start docker
    sudo systemctl enable docker
  fi
}

check_docker_running() {
  if ! docker info > /dev/null 2>&1; then
    log_error "Docker is installed but is not running."
    if [[ "${NF_OS}" == "macos" ]]; then
      log_error "Start Docker Desktop, wait for it to finish starting, then re-run setup."
    else
      log_error "Start the Docker service with 'sudo systemctl start docker', then re-run setup."
    fi
    return 1
  fi
}

resolve_falkordb_image() {
  if ! docker pull "${NF_FALKORDB_IMAGE}"; then
    log_error "The pinned FalkorDB image ${NF_FALKORDB_IMAGE} could not be resolved."
    log_error "Check Docker Hub access and the pin in pins.env, then re-run setup."
    return 1
  fi
}

create_falkordb_action() {
  docker run -d \
    --name falkordb \
    --restart unless-stopped \
    --label "${NF_FALKORDB_LABEL}" \
    --mount source=novel-forge-falkordb-data,target=/var/lib/falkordb/data \
    -p 127.0.0.1:6379:6379 \
    "${NF_FALKORDB_IMAGE}"
}

framework_falkordb_container() {
  docker ps -a \
    --filter "label=${NF_FALKORDB_LABEL}" \
    --format '{{.ID}}' | awk 'NR == 1 { print; exit }'
}

check_falkordb_running() {
  local container

  container="$(framework_falkordb_container)"
  if [[ -z "$container" ]] ||
     ! docker ps --filter "id=${container}" --format '{{.ID}}' | grep -q .; then
    log_error "FalkorDB is not running after installation."
    log_error "Inspect the container carrying label ${NF_FALKORDB_LABEL}, then re-run setup."
    return 1
  fi
}

set_falkordb_restart_policy_action() {
  local container
  container="$(framework_falkordb_container)"
  [[ -n "$container" ]] || return 1
  docker update --restart unless-stopped "$container"
}

check_falkordb_restart_policy() {
  local policy

  local container
  container="$(framework_falkordb_container)"
  [[ -n "$container" ]] || return 1
  policy="$(docker inspect --format '{{.HostConfig.RestartPolicy.Name}}' "$container")" || return 1
  if [[ "$policy" != "unless-stopped" ]]; then
    log_error "FalkorDB restart policy is '${policy:-unset}', not 'unless-stopped'."
    log_error "Run 'docker update --restart unless-stopped falkordb', then re-run setup."
    return 1
  fi
}

install_docker_falkordb() {
  log_info "Step 2/8: Setting up Docker & FalkorDB..."

  # Docker
  if ! command -v docker &>/dev/null; then
    log_info "Installing Docker..."
    if [[ "$NF_OS" == "linux" ]]; then
      install_docker_action || {
        log_error "Docker installation failed."
        log_error "Follow https://docs.docker.com/engine/install/ and re-run setup."
        return 1
      }
      log_warn "You were added to the docker group. You may need to log out and back in."
    elif [[ "$NF_OS" == "macos" ]]; then
      log_error "Please install Docker Desktop for Mac: https://www.docker.com/products/docker-desktop/"
      log_error "Then re-run this setup."
      return 1
    fi
  fi
  check_docker_installed || return 1
  log_ok "Docker installed"

  if ! docker info > /dev/null 2>&1; then
    start_docker_action || {
      log_error "Docker could not be started or enabled."
      log_error "Start Docker manually, then re-run setup."
      return 1
    }
  fi
  check_docker_running || return 1
  log_ok "Docker running"

  local container
  container="$(framework_falkordb_container)"
  if [[ -z "$container" ]]; then
    log_info "Creating FalkorDB container..."
    resolve_falkordb_image || return 1
    create_falkordb_action || {
      log_error "FalkorDB container creation failed."
      log_error "Review the Docker error above, correct it, then re-run setup."
      return 1
    }
    check_falkordb_running || return 1
    check_falkordb_restart_policy || return 1
    log_ok "FalkorDB container created and running"
  elif ! docker ps --filter "id=${container}" --format '{{.ID}}' | grep -q .; then
    log_info "Starting existing FalkorDB container..."
    docker start "$container" || {
      log_error "FalkorDB could not be started."
      log_error "Run 'docker logs falkordb', correct the reported error, then re-run setup."
      return 1
    }
    set_falkordb_restart_policy_action || {
      log_error "FalkorDB restart policy could not be set."
      log_error "Run 'docker update --restart unless-stopped falkordb', then re-run setup."
      return 1
    }
    check_falkordb_running || return 1
    check_falkordb_restart_policy || return 1
    log_ok "FalkorDB started"
  else
    check_falkordb_running || return 1
    log_ok "FalkorDB already running"
  fi

  echo ""
}

# ─── Step 3: uv (Python package manager) ───────────────────────────────────

install_uv_action() {
  curl -LsSf "https://astral.sh/uv/${NF_UV_VERSION}/install.sh" | sh
}

check_uv_installed() {
  local found

  if [[ "${NF_UV}" == "uv" ]] && ! command -v uv > /dev/null 2>&1; then
    log_error "uv is still missing after installation."
    log_error "Install uv ${NF_UV_VERSION} from https://docs.astral.sh/uv/ and re-run setup."
    return 1
  fi
  found="$(nf_uv_version)" || {
    log_error "uv at ${NF_UV} could not be executed."
    log_error "Reinstall uv ${NF_UV_VERSION} and re-run setup."
    return 1
  }
  if ! nf_version_at_least "$found" "${NF_UV_VERSION}"; then
    log_error "uv ${found} is below the required version ${NF_UV_VERSION}."
    log_error "Upgrade uv and re-run setup."
    return 1
  fi
}

install_uv() {
  log_info "Step 3/8: Installing uv (Python package manager)..."

  if [[ "$NF_UV" == "uv" ]] && ! command -v uv &>/dev/null; then
    install_uv_action || {
      log_error "uv ${NF_UV_VERSION} installation failed."
      log_error "Install that version from https://docs.astral.sh/uv/ and re-run setup."
      return 1
    }
    if command -v uv &>/dev/null; then
      NF_UV="$(command -v uv)"
    elif [[ -x "${HOME}/.local/bin/uv" ]]; then
      NF_UV="${HOME}/.local/bin/uv"
    fi
  fi
  check_uv_installed || return 1
  log_ok "uv ${NF_UV_VERSION} or newer installed"

  echo ""
}

# ─── Step 4: MCP Servers ───────────────────────────────────────────────────

clone_pinned_repo_action() {
  local component="$1" repository="$2" ref="$3" destination="$4"

  mkdir -p "$(dirname "$destination")"
  if ! git init "$destination" ||
     ! git -C "$destination" remote add origin "$repository" ||
     ! git -C "$destination" fetch --depth 1 origin "$ref" ||
     ! git -C "$destination" checkout --detach FETCH_HEAD; then
    rm -rf -- "$destination"
    log_error "${component} ref ${ref} could not be resolved from ${repository}."
    log_error "Check network access and the ref in pins.env, then re-run setup."
    return 1
  fi
}

check_pinned_repo() {
  local component="$1" destination="$2" ref="$3"
  local actual expected

  if [[ ! -d "${destination}/.git" ]]; then
    log_error "${component} repository is missing after installation."
    log_error "Remove ${destination} if it is incomplete, then re-run setup."
    return 1
  fi
  actual="$(git -C "$destination" rev-parse HEAD)" || return 1
  expected="$(git -C "$destination" rev-parse "${ref}^{commit}")" || return 1
  if [[ "$actual" != "$expected" ]]; then
    log_error "${component} resolved to ${actual}, not pinned ref ${ref}."
    log_error "Remove ${destination} and re-run setup to restore the pinned ref."
    return 1
  fi
}

install_graphiti_dependencies_action() {
  local graphiti_mcp="${NF_GRAPHITI_DIR}/mcp_server"
  local locked_requirements="${graphiti_mcp}/.novel-forge-requirements.txt"

  NF_INSTALL_STRATEGY=""
  "${NF_UV}" venv "${graphiti_mcp}/.venv" || return 1
  if "${NF_UV}" sync --frozen --directory "$graphiti_mcp"; then
    NF_INSTALL_STRATEGY="uv sync with upstream lockfile"
    return 0
  fi

  log_warn "Graphiti uv sync failed; trying locked uv pip installation."
  if "${NF_UV}" export --frozen --directory "$graphiti_mcp" \
       --format requirements-txt --output-file "$locked_requirements" &&
     "${NF_UV}" pip install --python "${graphiti_mcp}/.venv/bin/python" \
       --require-hashes -r "$locked_requirements"; then
    rm -f "$locked_requirements"
    NF_INSTALL_STRATEGY="uv pip with exported lockfile"
    return 0
  fi
  rm -f "$locked_requirements"
  log_error "Graphiti dependencies failed with both locked installation strategies."
  log_error "Review the uv errors above, correct Python or network access, then re-run setup."
  return 1
}

check_graphiti_install() {
  local graphiti_mcp="${NF_GRAPHITI_DIR}/mcp_server"

  check_pinned_repo "Graphiti Memory MCP" "${NF_GRAPHITI_DIR}" "${NF_GRAPHITI_REF}" || return 1
  if [[ ! -x "${graphiti_mcp}/.venv/bin/python" || ! -f "${graphiti_mcp}/main.py" ]]; then
    log_error "Graphiti Memory MCP installation is incomplete."
    log_error "Remove ${NF_GRAPHITI_DIR} and re-run setup."
    return 1
  fi
}

install_graphiti_component() {
  log_info "Installing Graphiti Memory MCP server..."
  clone_pinned_repo_action "Graphiti Memory MCP" "${NF_GRAPHITI_REPO}" \
    "${NF_GRAPHITI_REF}" "${NF_GRAPHITI_DIR}" || return 1
  install_graphiti_dependencies_action || return 1
  check_graphiti_install || return 1
  NF_GRAPHITI_OWNER_TOKEN="novel-forge:${NF_FRAMEWORK_VERSION}:$(date -u '+%Y%m%dT%H%M%SZ'):$$"
  printf '%s\n' "$NF_GRAPHITI_OWNER_TOKEN" > "${NF_GRAPHITI_DIR}/.novel-forge-owner" || return 1
  NF_GRAPHITI_CREATED=true
  log_info "Graphiti installation strategy: ${NF_INSTALL_STRATEGY}"
  log_ok "Graphiti Memory MCP installed"
}

install_mcp_servers() {
  log_info "Step 4/8: Installing MCP servers..."

  if [[ "$NF_WITH_GRAPHITI" == true ]]; then
    mkdir -p "${NF_MCP_DIR}"
  fi

  if [[ "$NF_WITH_GRAPHITI" == true ]]; then
    if [[ ! -d "${NF_GRAPHITI_DIR}" ]]; then
      install_graphiti_component || return 1
    else
      check_graphiti_install || return 1
      log_ok "Graphiti Memory MCP already installed"
    fi
    NF_GRAPHITI_INSTALL_STATE=installed
  else
    log_info "Graphiti Memory MCP declined"
  fi

  echo ""
}

# ─── Step 5: API Keys ──────────────────────────────────────────────────────

configure_api_keys() {
  log_info "Step 5/8: Configuring API keys..."
  echo ""
  log_info "Optional AI components may need provider credentials."
  log_info "Credentials are stored only in ${NF_SECRET_FILE}."
  echo ""

  nf_secret_store_ensure || return 1
  nf_import_shell_secrets || return 1

  if [[ "$NF_WITH_GRAPHITI" == true ]]; then
    log_info "An OpenAI API key is required for the knowledge graph."
    log_info "Get one at: https://platform.openai.com/api-keys"
    echo ""
    if [[ -n "${OPENAI_API_KEY:-}" ]] && ! nf_secret_get OPENAI_API_KEY > /dev/null; then
      nf_secret_write OPENAI_API_KEY "$OPENAI_API_KEY" || return 1
    fi
    nf_configure_openai_secret || return 1
    if nf_secret_get OPENAI_API_KEY > /dev/null; then
      NF_GRAPHITI_CREDENTIAL_STATE=present
    fi
  fi

  echo ""
}

# ─── Helper: Generate environment file for services ─────────────────────────

generate_env_file() {
  nf_secret_store_ensure
}

# ─── Step 6: Novels Repository ─────────────────────────────────────────────

nf_deploy_repository_scaffolding() {
  local payload="${NF_PAYLOAD_DIR}"
  local tmpl

  nf_deploy_file "${SCRIPT_DIR}/.gitignore" "${NF_NOVELS_DIR}" ".gitignore" || return 1
  for tmpl in "${payload}"/*.tmpl; do
    [[ -f "$tmpl" ]] || continue
    nf_deploy_file "$tmpl" "${NF_NOVELS_DIR}" \
      ".novel-forge/templates/$(basename "$tmpl")" || return 1
  done
}

nf_deploy_editorial_payload() {
  local payload="${NF_PAYLOAD_DIR}"

  nf_deploy_file "${payload}/AGENTS.md" "${NF_NOVELS_DIR}" "AGENTS.md" || return 1
  nf_deploy_file "${payload}/AI Prompt.md" "${NF_NOVELS_DIR}" "AI Prompt.md" || return 1
  nf_deploy_file "${payload}/references/narrative-patterns.md" "${NF_NOVELS_DIR}" \
    ".opencode/references/narrative-patterns.md" || return 1
  nf_deploy_skills "$payload" "${NF_NOVELS_DIR}"
}

setup_novels_repo() {
  log_info "Step 6/8: Setting up your novels repository..."

  # Create the novels directory and initialize git
  if [[ ! -d "${NF_NOVELS_DIR}" ]]; then
    mkdir -p "${NF_NOVELS_DIR}" || return 1
    git -C "${NF_NOVELS_DIR}" init || return 1
    log_ok "Created novels repository at ${NF_NOVELS_DIR}"
  elif [[ ! -d "${NF_NOVELS_DIR}/.git" ]]; then
    git -C "${NF_NOVELS_DIR}" init || return 1
    log_ok "Initialized git in existing ${NF_NOVELS_DIR}"
  else
    log_ok "Novels repository exists at ${NF_NOVELS_DIR}"
  fi

  # Ensure git identity is configured before any commits
  configure_git_identity || return 1

  # Create DropZone
  mkdir -p "${NF_DROPZONE}" || return 1
  log_ok "DropZone created at ${NF_DROPZONE}"

  # Create .inbox
  mkdir -p "${NF_NOVELS_DIR}/.inbox" || return 1

  # enforce-canon-os-boundary Task 2.6: the repository-root .forge/received/
  # tree (the chapter-review skill's fallback write location before a series
  # can be identified) exists before its write ACL is ever applied, in
  # nf_service_account_apply_acls below.
  mkdir -p "${NF_NOVELS_DIR}/.forge/received" || return 1

  # Copy framework files into the novels repo
  log_info "Installing Novel Forge framework files..."

  local payload="${NF_PAYLOAD_DIR}"
  local skill_count

  nf_deploy_reset || return 1
  skill_count="$(nf_deploy_editorial_payload)" || return 1
  log_ok "  ${skill_count} skills"

  if ! nf_region_boundary_enable_allowed; then
    migrate_0_6_0_document_lifecycle || return 1
  fi
  nf_create_series_staging || return 1

  # opencode.json (generated with user-specific paths)
  install_opencode_json || return 1
  log_ok "  opencode.json"

  nf_deploy_repository_scaffolding || return 1
  log_ok "  .gitignore"
  log_ok "  templates"

  nf_deploy_summary

  # Initial commit
  if ! git -C "${NF_NOVELS_DIR}" log --oneline -1 &>/dev/null; then
    git -C "${NF_NOVELS_DIR}" add -A || return 1
    git -C "${NF_NOVELS_DIR}" commit -m "Initialize Novel Forge framework

- AGENTS.md: Editorial continuity system rules
- AI Prompt.md: Prose style rules
- opencode.json: MCP server configuration
- Skills: continuity-checker, prose-auditor, world-bible, manuscript-processor
- Templates: SERIES.yaml, characters.md, locks.yaml, timeline.md" || return 1
    log_ok "Initial commit created"
  fi

  echo ""
}

# ─── Service Account Provisioning (enforce-canon-os-boundary Task Group 1) ──
#
# Creates the hidden novel-forge-agent account, its primary group, the
# novel-forge-status group, and its state directory — or re-hardens them in
# place when they already exist and verify as Novel-Forge-owned. The actual
# account-management logic lives in lib/service_account.sh; this wrapper only
# turns its result globals into the install's fail-closed abort, matching how
# every other install step in this file reports failure.
#
# ACL grants, service-unit conversion to the service account, and the
# watcher's ACL normaliser are later waves (service-account-isolation Task
# Groups 2-4) and are not performed here.
nf_service_account_provision() {
  log_info "Provisioning the ${NF_SERVICE_ACCOUNT_NAME} service account..."

  if nf_service_account_ensure; then
    case "$NF_SERVICE_ACCOUNT_RESULT" in
      created)  log_ok "Created service account ${NF_SERVICE_ACCOUNT_NAME}" ;;
      hardened) log_ok "Service account ${NF_SERVICE_ACCOUNT_NAME} already existed and verified as Novel Forge's; re-hardened" ;;
    esac
    return 0
  fi

  case "$NF_SA_FAIL_REASON" in
    missing_privilege)
      log_error "Cannot provision ${NF_SERVICE_ACCOUNT_NAME}: ${NF_SA_FAIL_DETAIL}"
      log_error "Install sudo, or run setup as root, and re-run setup."
      ;;
    missing_tooling)
      log_error "Cannot provision ${NF_SERVICE_ACCOUNT_NAME}: ${NF_SA_FAIL_DETAIL}"
      log_error "Install the missing tool and re-run setup."
      ;;
    name_conflict)
      log_error "Cannot provision ${NF_SERVICE_ACCOUNT_NAME}: ${NF_SA_FAIL_DETAIL}"
      log_error "Novel Forge will not adopt, harden, or reuse an account or group it cannot prove it created."
      log_error "Remove or rename the conflicting account/group yourself, then re-run setup."
      ;;
    uid_space_exhausted)
      log_error "Cannot provision ${NF_SERVICE_ACCOUNT_NAME}: no unused UID below 500 is available on this host."
      ;;
    state_dir_failed | creation_failed | verification_failed | *)
      log_error "Cannot provision ${NF_SERVICE_ACCOUNT_NAME}: ${NF_SA_FAIL_DETAIL:-provisioning failed (${NF_SA_FAIL_REASON})}"
      ;;
  esac
  log_error "Installation SHALL NOT proceed with the author's own OS account running the managed service while claiming the OS-enforced boundary."
  return 1
}

# ─── Pre-Existing Metadata Baseline (enforce-canon-os-boundary Task 2.19) ───
#
# Tasks 2.1-2.18 (the ACL grants this baseline exists to let uninstall
# restore from) are a later wave and are not implemented here. This call
# site is wired now, ahead of them, because the metadata-capture requirement
# is explicit that a fresh install captures this baseline before any
# ACL-grant step runs — not only on upgrade — and the capture mechanism
# (lib/metadata.sh, Tasks 11.2-11.4) already exists. Nothing downstream
# restores from this baseline yet; that is Task 12.3, a later wave.
#
# Captured once: the capture-before-mutate guarantee this baseline exists to
# provide depends on it never reflecting state an ACL grant already changed,
# so a baseline file that already exists is left alone rather than
# recomputed from (possibly already-mutated) current state.
NF_METADATA_BASELINE_FILE="${NF_METADATA_BASELINE_FILE:-${NF_CONFIG_DIR}/metadata-baseline.jsonl}"

# Captures a path's own metadata plus every ancestor directory between it and
# $HOME (or the filesystem root, for a path outside $HOME) — the same
# ancestor-traversal shape the off-repository access requirement specifies
# for the ACL grants themselves (lib/platform.sh's nf_path_ancestors, shared
# with nf_acl_grant_ancestors_traverse below so capture and grant always
# agree on exactly which ancestors are in scope).
nf_capture_path_and_ancestors() {
  local target="$1"
  local dir chain=()

  while IFS= read -r dir; do
    chain+=("$dir")
  done < <(nf_path_ancestors "$target")

  nf_metadata_capture_paths "$NF_METADATA_BASELINE_FILE" "$target" || return 1
  if [[ ${#chain[@]} -gt 0 ]]; then
    nf_metadata_capture_paths "$NF_METADATA_BASELINE_FILE" "${chain[@]}" || return 1
  fi
}

nf_capture_fresh_install_metadata_baseline() {
  local xdg_dir

  if [[ "$(marker_get metadata_baseline_captured 2> /dev/null)" == true ]]; then
    log_info "Metadata baseline already captured at ${NF_METADATA_BASELINE_FILE}; not recapturing."
    return 0
  fi

  # Task 11.6/11.13: a baseline file on disk without the completion marker
  # above means a prior capture was interrupted, not that it finished — the
  # marker is set only once every step below has succeeded. Resuming in
  # NF_METADATA_CAPTURE_MODE=resume skips every path lib/metadata.sh already
  # recorded and captures only what is missing, so re-entering here never
  # re-captures (and so never overwrites) a path with state an ACL grant may
  # have already changed since the interruption.
  if [[ -f "$NF_METADATA_BASELINE_FILE" ]]; then
    log_info "Resuming an interrupted metadata baseline capture at ${NF_METADATA_BASELINE_FILE}..."
    NF_METADATA_CAPTURE_MODE=resume
  else
    log_info "Capturing pre-existing ownership and permission metadata before any ACL grant..."
    NF_METADATA_CAPTURE_MODE=replace
  fi

  if [[ -d "$NF_NOVELS_DIR" ]]; then
    nf_metadata_capture_tree "$NF_METADATA_BASELINE_FILE" "$NF_NOVELS_DIR" || {
      log_error "Could not fully capture the novels repository's pre-existing metadata baseline."
      [[ -n "$NF_METADATA_SKIPPED_PATHS" ]] && log_error "${NF_METADATA_SKIPPED_PATHS}"
      return 1
    }
  fi

  if [[ -e "$NF_OPENCODE" ]]; then
    nf_capture_path_and_ancestors "$NF_OPENCODE" || {
      log_error "Could not capture the OpenCode binary's pre-existing metadata baseline."
      return 1
    }
  fi

  for xdg_dir in \
    "${HOME}/.config/opencode" "${HOME}/.local/share/opencode" \
    "${HOME}/.cache/opencode" "${HOME}/.local/state/opencode"; do
    [[ -e "$xdg_dir" ]] || continue
    nf_capture_path_and_ancestors "$xdg_dir" || return 1
    nf_metadata_capture_tree "$NF_METADATA_BASELINE_FILE" "$xdg_dir" || {
      log_error "Could not fully capture ${xdg_dir}'s pre-existing metadata baseline."
      [[ -n "$NF_METADATA_SKIPPED_PATHS" ]] && log_error "${NF_METADATA_SKIPPED_PATHS}"
      return 1
    }
  done

  if [[ "$NF_OS" == "macos" && -e "${HOME}/.config/novel-forge/env" ]]; then
    nf_capture_path_and_ancestors "${HOME}/.config/novel-forge/env" || {
      log_error "Could not capture the secret-store env file's pre-existing metadata baseline."
      return 1
    }
  fi

  marker_set metadata_baseline_captured true || return 1
  log_ok "Metadata baseline captured at ${NF_METADATA_BASELINE_FILE}"
}

# ─── ACL-Based Access Grants (enforce-canon-os-boundary Task Group 2) ───────
#
# Applies the actual OS-level boundary on top of lib/platform.sh's ACL
# primitives: read-and-traverse everywhere in the novels repository, write
# only in each series' .forge/staging/ and .forge/received/ trees (and the
# repository-root .forge/received/ tree), and the narrowly enumerated
# off-repository grants service-account-isolation names — the OpenCode
# binary, its own XDG application directories, and (macOS only) the
# secret-store env file — each with traverse-only access on every ancestor
# directory between $HOME (or the filesystem root) and the target.
#
# Deliberately not granted here: an ACL on the service account's own state
# directory. That directory is chowned directly to the service account by
# nf_service_account_ensure_state_dir() in lib/service_account.sh, so the
# account already has full owner access to it through ordinary Unix
# ownership; an ACL entry on top of that would grant nothing an owner does
# not already have.
#
# Runs after nf_capture_fresh_install_metadata_baseline, so every path this
# changes has its pre-existing state recorded first, and before the managed
# service is installed. Converting the service units to run as this account
# and the startup health probe are later waves (service-account-isolation
# Task Groups 3-4) and are not performed here.
nf_service_account_apply_acls() {
  local account="$NF_SERVICE_ACCOUNT_NAME"
  local xdg_dir

  log_info "Applying the ${account} service account's filesystem access grants..."

  if ! nf_acl_filesystem_capable "$NF_NOVELS_DIR"; then
    log_error "The filesystem carrying ${NF_NOVELS_DIR} does not support the ACL mechanism ${NF_OS} requires."
    log_error "Installation SHALL NOT fall back to a weaker grant while claiming the OS-enforced boundary."
    return 1
  fi

  nf_acl_grant_tree_read "$NF_NOVELS_DIR" "$account" || {
    log_error "Could not grant ${account} read access to ${NF_NOVELS_DIR}: ${NF_ACL_FAIL_DETAIL}"
    return 1
  }
  # Task 2.6: setup_novels_repo() creates this on a fresh install, but an
  # existing install upgraded or repaired through this same function never
  # ran setup_novels_repo() and may predate this directory entirely —
  # granting an ACL to a directory that does not exist is not satisfying
  # this requirement, it is failing closed on every such install.
  mkdir -p "${NF_NOVELS_DIR}/.forge/received" || return 1
  nf_acl_grant_tree_write "${NF_NOVELS_DIR}/.forge/received" "$account" || {
    log_error "Could not grant ${account} write access to ${NF_NOVELS_DIR}/.forge/received: ${NF_ACL_FAIL_DETAIL}"
    return 1
  }

  # Every series' .forge/staging/ and .forge/received/ — the same sweep that
  # already creates .forge/staging/ on every install, upgrade, and --repair
  # run, extended (Task 2.15) to also grant this account's write ACL there.
  nf_create_series_staging || return 1

  if [[ -e "$NF_OPENCODE" ]]; then
    # A system-wide OpenCode (/usr/local/bin/opencode) is root-owned and
    # already world-executable, so the account can run it with no ACL at
    # all — and setfacl on a file the author does not own fails with EPERM
    # regardless. The requirement is that the account can execute the
    # binary, not that an ACL entry exists, so ask the account first and
    # only grant when the answer is no. The post-check runs either way: a
    # skip still has to prove the access it is claiming.
    if ! nf_acl_account_can "$account" x "$NF_OPENCODE"; then
      nf_acl_grant_binary_read_execute "$NF_OPENCODE" "$account" || {
        log_error "Could not grant ${account} execute access to ${NF_OPENCODE}: ${NF_ACL_FAIL_DETAIL}"
        return 1
      }
      nf_acl_grant_ancestors_traverse "$NF_OPENCODE" "$account" || {
        log_error "Could not grant ${account} traverse access to an ancestor of ${NF_OPENCODE}: ${NF_ACL_FAIL_DETAIL}"
        return 1
      }
    fi
    nf_acl_account_can "$account" x "$NF_OPENCODE" || {
      log_error "${account} still cannot execute ${NF_OPENCODE} after granting access."
      log_error "The managed editorial service cannot start without it."
      return 1
    }
  fi

  for xdg_dir in \
    "${HOME}/.config/opencode" "${HOME}/.local/share/opencode" \
    "${HOME}/.cache/opencode" "${HOME}/.local/state/opencode"; do
    mkdir -p "$xdg_dir" || return 1
    nf_acl_grant_tree_read_write "$xdg_dir" "$account" || {
      log_error "Could not grant ${account} access to ${xdg_dir}: ${NF_ACL_FAIL_DETAIL}"
      return 1
    }
    nf_acl_grant_ancestors_traverse "$xdg_dir" "$account" || {
      log_error "Could not grant ${account} traverse access to an ancestor of ${xdg_dir}: ${NF_ACL_FAIL_DETAIL}"
      return 1
    }
  done

  if [[ "$NF_OS" == "macos" && -e "${HOME}/.config/novel-forge/env" ]]; then
    nf_acl_grant_file_read_only "${HOME}/.config/novel-forge/env" "$account" || {
      log_error "Could not grant ${account} read access to the secret-store env file: ${NF_ACL_FAIL_DETAIL}"
      return 1
    }
    nf_acl_grant_ancestors_traverse "${HOME}/.config/novel-forge/env" "$account" || {
      log_error "Could not grant ${account} traverse access to an ancestor of the secret-store env file: ${NF_ACL_FAIL_DETAIL}"
      return 1
    }
  fi

  # The novels working directory itself: the repository-wide read grant
  # above touches everything inside it, but confers nothing to reach it
  # through a closed ancestor above it (Task 2.14).
  nf_acl_grant_ancestors_traverse "$NF_NOVELS_DIR" "$account" || {
    log_error "Could not grant ${account} traverse access to an ancestor of ${NF_NOVELS_DIR}: ${NF_ACL_FAIL_DETAIL}"
    return 1
  }

  nf_verify_acl_grants "$account" || return 1

  # Task 3.5's heartbeat/log area: a plain Unix-permission directory, not an
  # ACL grant (see nf_health_probe_provision_status_dir()'s own header for
  # why), provisioned here rather than as its own top-level fresh_install()/
  # run_repair() step so that stubbing this single function — the existing
  # convention every install-flow test in this project already follows —
  # continues to cover it, with no separate stub required.
  nf_health_probe_provision_status_dir || return 1

  log_ok "Service account access grants applied and verified"
}

# Tasks 2.17-2.18: the full post-grant verification sweep, failing closed
# (not merely warning) the same way every other provisioning step in this
# file does, since a grant that cannot be verified is, by this capability's
# own fail-closed requirement, not a grant this install is allowed to claim.
nf_verify_acl_grants() {
  local account="$1"
  local xdg_dir probe

  if ! nf_acl_verify_no_unexpected_write "$NF_NOVELS_DIR" "$account"; then
    log_error "Post-grant verification found a protected path writable by ${account}:"
    log_error "${NF_ACL_FAIL_DETAIL}"
    return 1
  fi

  if [[ -e "$NF_OPENCODE" ]]; then
    probe=0
    nf_acl_account_can "$account" w "$NF_OPENCODE" || probe=$?
    if [[ $probe -eq 0 ]]; then
      log_error "Post-grant verification found the OpenCode binary writable by ${account}."
      return 1
    elif [[ $probe -eq 2 ]]; then
      log_error "Post-grant verification could not ask whether ${account} can write ${NF_OPENCODE}: ${NF_ACL_PROBE_DETAIL}"
      return 1
    fi
  fi

  for xdg_dir in \
    "${HOME}/.config/opencode" "${HOME}/.local/share/opencode" \
    "${HOME}/.cache/opencode" "${HOME}/.local/state/opencode"; do
    [[ -e "$xdg_dir" ]] || continue
    nf_acl_account_can "$account" r "$xdg_dir" || {
      log_error "Post-grant verification could not confirm ${account} can read ${xdg_dir}."
      return 1
    }
  done

  if [[ "$NF_OS" == "macos" && -e "${HOME}/.config/novel-forge/env" ]]; then
    probe=0
    nf_acl_account_can "$account" w "${HOME}/.config/novel-forge/env" || probe=$?
    if [[ $probe -eq 0 ]]; then
      log_error "Post-grant verification found the secret-store env file writable by ${account}."
      return 1
    elif [[ $probe -eq 2 ]]; then
      log_error "Post-grant verification could not ask whether ${account} can write the secret store: ${NF_ACL_PROBE_DETAIL}"
      return 1
    fi
  fi
}

# ─── Status Directory (enforce-canon-os-boundary Tasks 3.5, 2.14) ──────────
#
# The heartbeat file and the managed service's log output
# (service-account-isolation's status-and-logging requirement) live in a
# plain Unix-permission area, not an ACL grant: the agent creates both files
# itself, directly, every single time, so there is no moved-in-content /
# non-retroactive-inheritance gap here for an ACL to close the way there is
# under a protected tree. Owned <service-account>:<novel-forge-status
# group>, setgid so content the agent creates inside inherits the status
# group regardless of the agent's own primary group — the group ownership a
# plain creating process would otherwise carry is its own primary group, not
# this one. The traverse-only ACL grant on the parent directory still
# applies (Task 2.14: a literal path is not reachable through a closed
# ancestor), because this directory lives outside the author's home, where
# ambient permissions are not something this capability is willing to
# assume.
# lib/platform.sh's nf_acl_grant_ancestors_traverse() runs unprivileged,
# correct for every other ancestor-traverse grant in this file, which stops
# at $HOME and targets directories the author already owns. This one stops
# at "/" because NF_HEALTH_STATUS_DIR lives outside the author's home by
# design, so its ancestors (/var, /var/log on the real default) are
# root-owned, and setfacl/chmod +a on a path you do not own fails closed
# with EPERM regardless of what you are trying to grant. lib/platform.sh
# has no privileged variant of that primitive and this wave does not own
# that file, so the one-line grant command it would otherwise issue is
# reproduced here, routed through nf_sa_priv.
# Applies the same rule as nf_acl_grant_ancestors_traverse, which this
# cannot simply call: in a real installation the status directory sits under
# /var/log, whose ancestors are not the author's to change, so every step
# here goes through nf_sa_priv. The rule has to be repeated, so repeat all
# of it -- an ancestor the account can already walk through needs no entry,
# and the filesystem root is on a read-only volume on macOS, so asking for
# one there failed the installation over access the account already had.
nf_health_probe_grant_ancestor_traverse_priv() {
  local target="$1" account="$2"
  local dir

  NF_ACL_FAIL_DETAIL=""
  while IFS= read -r dir; do
    if nf_acl_account_can "$account" x "$dir"; then
      continue
    fi
    if [[ "$NF_OS" == "linux" ]]; then
      nf_sa_priv setfacl -m "u:${account}:x" "$dir" && continue
    else
      nf_sa_priv chmod +a "${account} allow search" "$dir" && continue
    fi
    # Refused. Only a problem if the account still cannot get through.
    nf_acl_account_can "$account" x "$dir" && continue
    NF_ACL_FAIL_DETAIL="could not grant traverse access on ${dir}"
    return 1
  done < <(nf_path_ancestors "$target" "/")
}

nf_health_probe_provision_status_dir() {
  local account="$NF_SERVICE_ACCOUNT_NAME"
  local status_group="${NF_SERVICE_STATUS_GROUP}"

  if [[ ! -d "$NF_HEALTH_STATUS_DIR" ]]; then
    nf_sa_priv mkdir -p "$NF_HEALTH_STATUS_DIR" || {
      log_error "Could not create ${NF_HEALTH_STATUS_DIR} for the managed service's heartbeat and log output."
      return 1
    }
  fi
  nf_sa_priv chown "${account}:${status_group}" "$NF_HEALTH_STATUS_DIR" || {
    log_error "Could not set ownership of ${NF_HEALTH_STATUS_DIR} to ${account}:${status_group}."
    return 1
  }
  nf_sa_priv chmod 2750 "$NF_HEALTH_STATUS_DIR" || {
    log_error "Could not set permissions on ${NF_HEALTH_STATUS_DIR}."
    return 1
  }
  nf_health_probe_grant_ancestor_traverse_priv "$NF_HEALTH_STATUS_DIR" "$account" || {
    log_error "Could not grant ${account} traverse access to an ancestor of ${NF_HEALTH_STATUS_DIR}: ${NF_ACL_FAIL_DETAIL}"
    return 1
  }
  log_ok "Status directory ${NF_HEALTH_STATUS_DIR} ready (readable by ${status_group})"
}

# ─── Helper: Configure git identity ────────────────────────────────────────

configure_git_identity() {
  local novels_dir="${NF_NOVELS_DIR}"

  # Check if git identity is configured (local or global)
  local has_name="" has_email="" status
  if has_name="$(git -C "$novels_dir" config --get user.name)"; then
    :
  else
    status=$?
    if [[ $status -ne 1 ]]; then
      log_error "Git could not read user.name for ${novels_dir}."
      log_error "Correct the git error above, then re-run setup."
      return "$status"
    fi
  fi
  if has_email="$(git -C "$novels_dir" config --get user.email)"; then
    :
  else
    status=$?
    if [[ $status -ne 1 ]]; then
      log_error "Git could not read user.email for ${novels_dir}."
      log_error "Correct the git error above, then re-run setup."
      return "$status"
    fi
  fi

  if [[ -z "$has_name" || -z "$has_email" ]]; then
    echo ""
    log_info "Git needs your name and email for commit history."
    log_info "(This is stored locally in your novels repo only.)"
    echo ""

    if [[ -z "$has_name" ]]; then
      local git_name
      prompt_value "Your name (e.g., Jane Smith)" git_name
      if [[ -n "$git_name" ]]; then
        git -C "$novels_dir" config user.name "$git_name"
      fi
    fi

    if [[ -z "$has_email" ]]; then
      local git_email
      prompt_value "Your email" git_email
      if [[ -n "$git_email" ]]; then
        git -C "$novels_dir" config user.email "$git_email"
      fi
    fi

    if ! git -C "$novels_dir" config --get user.name > /dev/null; then
      git -C "$novels_dir" config user.name "Novel Forge Author"
      log_warn "No name given; using 'Novel Forge Author' for this repository."
    fi
    if ! git -C "$novels_dir" config --get user.email > /dev/null; then
      git -C "$novels_dir" config user.email "author@novel-forge.local"
      log_warn "No email given; using 'author@novel-forge.local' for this repository."
    fi
    log_info "Change it later with: git -C ${novels_dir} config user.name 'Your Name'"

    log_ok "Git identity configured"
  fi
}

# ─── Helper: Generate opencode.json ────────────────────────────────────────

nf_append_permission_rule() {
  local destination="$1"
  local action="$2"
  local resource="$3"
  local effect="$4"

  jq -nc --arg action "$action" --arg resource "$resource" --arg effect "$effect" \
    '{action:$action,resource:$resource,effect:$effect}' >> "$destination"
}

nf_append_shell_write_denials() {
  local destination="$1"
  local resource="$2"

  # Emitted with one jq invocation rather than one per pattern. This list is
  # written for every protected resource, and a process per rule measured at
  # eleven seconds for a single configuration pass on a two-core machine,
  # paid again by every test that drives an install or a migration.
  jq -nc --arg r "$resource" '
    [
      "cp * \($r)",
      "mv * \($r)",
      "tee *\($r)*",
      "sed -i *\($r)*",
      "sed -i* *\($r)*",
      "dd *of=\($r)*",
      "install * \($r)",
      "rsync * \($r)",
      "truncate *\($r)*",
      "touch *\($r)*",
      "rm *\($r)*",
      "rmdir *\($r)*",
      "mkdir *\($r)*",
      "ln *\($r)*",
      "chmod *\($r)*",
      "chown *\($r)*",
      "python *\($r)*",
      "python3 *\($r)*",
      "perl *\($r)*",
      "ruby *\($r)*",
      "node *\($r)*",
      "bash -c *\($r)*",
      "sh -c *\($r)*",
      "git restore * -- \($r)",
      "git checkout * -- \($r)",
      "patch \($r) *",
      "tar * -C \($r | rtrimstr("/*"))",
      "*> \($r)*",
      "*>> \($r)*",
      "* > \($r)*",
      "* >> \($r)*"
    ][] | {action: "shell", resource: ., effect: "deny"}
  ' >> "$destination"
}

nf_add_generated_permissions() {
  local generated="$1"
  local rules="${generated}.permissions.jsonl"
  local permissions="${generated}.permissions.json"
  local merged="${generated}.with-permissions"
  local resource

  : > "$rules"
  if nf_region_boundary_enable_allowed; then
    for resource in \
      "*/canon/*" \
      "*/lore/*" \
      "*/manuscript/*" \
      "*/outline/*" \
      "*/SERIES.yaml" \
      "*/.forge/promotions/*" \
      "*/.forge/lifecycle.jsonl" \
      "*/.forge/lifecycle.seal" \
      "${NF_NOVELS_DIR}/*/canon/*" \
      "${NF_NOVELS_DIR}/*/lore/*" \
      "${NF_NOVELS_DIR}/*/manuscript/*" \
      "${NF_NOVELS_DIR}/*/outline/*" \
      "${NF_NOVELS_DIR}/*/SERIES.yaml" \
      "${NF_NOVELS_DIR}/*/.forge/promotions/*" \
      "${NF_NOVELS_DIR}/*/.forge/lifecycle.jsonl" \
      "${NF_NOVELS_DIR}/*/.forge/lifecycle.seal"; do
      nf_append_permission_rule "$rules" edit "$resource" deny || return 1
      nf_append_shell_write_denials "$rules" "$resource" || return 1
    done
    nf_append_permission_rule "$rules" shell "git commit" deny || return 1
    nf_append_permission_rule "$rules" shell "git commit *" deny || return 1
    nf_append_permission_rule "$rules" shell "git -C * commit *" deny || return 1
    nf_append_permission_rule "$rules" edit "*/.forge/staging/*" allow || return 1
    nf_append_permission_rule "$rules" edit \
      "${NF_NOVELS_DIR}/*/.forge/staging/*" allow || return 1

    for resource in \
      "*/canon/*" \
      "*/lore/*" \
      "*/manuscript/*" \
      "*/outline/*" \
      "${NF_NOVELS_DIR}/*/canon/*" \
      "${NF_NOVELS_DIR}/*/lore/*" \
      "${NF_NOVELS_DIR}/*/manuscript/*" \
      "${NF_NOVELS_DIR}/*/outline/*"; do
      nf_append_permission_rule "$rules" read "$resource" allow || return 1
    done
  fi

  jq -s . "$rules" > "$permissions" || return 1
  jq --slurpfile permissions "$permissions" \
    '.permissions = $permissions[0]' "$generated" > "$merged" || return 1
  mv "$merged" "$generated"
  rm -f "$rules" "$permissions"
}

nf_dedupe_installed_permissions() {
  local config="${NF_NOVELS_DIR}/opencode.json"
  local staged="${config}.permissions.$$"
  local sum

  jq '.permissions = (reduce (.permissions // [])[] as $rule ([];
    if any(.[]; . == $rule) then . else . + [$rule] end
  ))' "$config" > "$staged" || {
    rm -f "$staged"
    return 1
  }
  if cmp -s "$staged" "$config"; then
    rm -f "$staged"
    return 0
  fi
  mv "$staged" "$config" || return 1
  sum="$(nf_sha256 "$config")" || return 1
  nf_manifest_record "$NF_NOVELS_DIR" opencode.json "$sum"
}

install_opencode_json() {
  # Generated to a staging path first so the installed file can be produced by
  # merging it with whatever the author already has.
  local generated="${NF_NOVELS_DIR}/.novel-forge/opencode.json.generated"
  local graphiti_enabled=false
  local graphiti_reason=""
  local configured="${generated}.configured"

  if [[ "$NF_WITH_GRAPHITI" == true ]]; then
    if [[ "$NF_GRAPHITI_INSTALL_STATE" != installed ]]; then
      graphiti_reason="installation has not completed"
    elif [[ "$NF_GRAPHITI_CREDENTIAL_STATE" != present ]]; then
      graphiti_reason="required credential OPENAI_API_KEY is absent"
    elif [[ "$NF_GRAPHITI_VERIFICATION_STATE" != verified ]]; then
      graphiti_reason="health verification ${NF_GRAPHITI_VERIFICATION_STATE}"
    else
      graphiti_enabled=true
    fi
  fi
  mkdir -p "$(dirname "$generated")" || return 1

  cat > "$generated" << JSONEOF || return 1
{
  "\$schema": "https://opencode.ai/config.json",
  "mcp": {
    "graphiti-memory": {
      "type": "local",
      "command": [
        "${NF_UV}",
        "run",
        "--isolated",
        "--directory",
        "${NF_GRAPHITI_DIR}/mcp_server",
        "--project",
        ".",
        "main.py",
        "--transport",
        "stdio",
        "--group-id",
        "novels"
      ],
      "environment": {
        "OPENAI_API_KEY": "{env:OPENAI_API_KEY}",
        "FALKORDB_URI": "redis://localhost:6379"
      },
      "enabled": ${graphiti_enabled}
    }
  }
}
JSONEOF

  if [[ "$NF_WITH_GRAPHITI" != true ]]; then
    jq 'del(.mcp["graphiti-memory"])' "$generated" > "$configured" || return 1
    mv "$configured" "$generated"
  elif [[ -n "$graphiti_reason" ]]; then
    jq --arg reason "$graphiti_reason" \
      '.mcp["graphiti-memory"].environment.NOVEL_FORGE_DISABLED_REASON = $reason' \
      "$generated" > "$configured" || return 1
    mv "$configured" "$generated"
  fi
  nf_add_generated_permissions "$generated" || return 1

  nf_deploy_config "$generated" "${NF_NOVELS_DIR}" "opencode.json" || return 1
  nf_dedupe_installed_permissions || return 1
  rm -f "$generated"
}

# ─── Step 7: Install Watcher Script ────────────────────────────────────────

install_watcher() {
  log_info "Step 7/8: Installing Novel Forge commands..."

  local watcher_bin="${HOME}/.local/bin/novel-forge-watcher"
  local author_bin="${HOME}/.local/bin/novel-forge"
  mkdir -p "${HOME}/.local/bin" || return 1

  # Create a wrapper script that sets the environment and runs the watcher
  cat > "$watcher_bin" << WATCHEREOF || return 1
#!/usr/bin/env bash
# Novel Forge watcher — auto-generated by setup.sh
# Do not edit; re-run setup.sh to regenerate.

export NF_DROPZONE="${NF_DROPZONE}"
export NF_NOVELS_DIR="${NF_NOVELS_DIR}"
export NF_OPENCODE_PORT="${NF_OPENCODE_PORT}"
export PATH="${HOME}/.opencode/bin:${HOME}/.local/bin:\${PATH}"

exec bash "${NF_NOVELS_DIR}/.novel-forge/watcher.sh"
WATCHEREOF
  [[ -f "$watcher_bin" ]] || return 1
  chmod +x "$watcher_bin" || return 1

  cat > "$author_bin" << CLIEOF || return 1
#!/usr/bin/env bash
# Novel Forge author commands — auto-generated by setup.sh
# Do not edit; re-run setup.sh to regenerate.

if [[ -r "${HOME}/.config/novel-forge/env" ]]; then
  set -a
  source "${HOME}/.config/novel-forge/env"
  set +a
fi

export NF_NOVELS_DIR="${NF_NOVELS_DIR}"
export PATH="${HOME}/.local/bin:\${PATH}"

exec bash "${NF_NOVELS_DIR}/.novel-forge/novel-forge" "\$@"
CLIEOF
  [[ -f "$author_bin" ]] || return 1
  chmod +x "$author_bin" || return 1
  marker_set "owned_watcher_launcher_sha256" "$(nf_sha256 "$watcher_bin")" || return 1
  marker_set "owned_author_launcher_sha256" "$(nf_sha256 "$author_bin")" || return 1

  mkdir -p "${NF_NOVELS_DIR}/.novel-forge" || return 1
  cp "${SCRIPT_DIR}/lib/watcher.sh" "${NF_NOVELS_DIR}/.novel-forge/watcher.sh" || return 1
  cp "${SCRIPT_DIR}/lib/platform.sh" "${NF_NOVELS_DIR}/.novel-forge/platform.sh" || return 1
  cp "${SCRIPT_DIR}/lib/notify.sh" "${NF_NOVELS_DIR}/.novel-forge/notify.sh" || return 1
  cp "${SCRIPT_DIR}/lib/intake.sh" "${NF_NOVELS_DIR}/.novel-forge/intake.sh" || return 1
  cp "${SCRIPT_DIR}/lib/promotion.sh" "${NF_NOVELS_DIR}/.novel-forge/promotion.sh" || return 1
  cp "${SCRIPT_DIR}/lib/confirm.sh" "${NF_NOVELS_DIR}/.novel-forge/confirm.sh" || return 1
  cp "${SCRIPT_DIR}/lib/untrusted.sh" "${NF_NOVELS_DIR}/.novel-forge/untrusted.sh" || return 1
  cp "${SCRIPT_DIR}/lib/ledger.sh" "${NF_NOVELS_DIR}/.novel-forge/ledger.sh" || return 1
  cp "${SCRIPT_DIR}/lib/findings.sh" "${NF_NOVELS_DIR}/.novel-forge/findings.sh" || return 1
  cp "${SCRIPT_DIR}/lib/lifecycle.sh" "${NF_NOVELS_DIR}/.novel-forge/lifecycle.sh" || return 1
  cp "${SCRIPT_DIR}/lib/health_probe.sh" "${NF_NOVELS_DIR}/.novel-forge/health_probe.sh" || return 1
  cp "${SCRIPT_DIR}/bin/novel-forge" "${NF_NOVELS_DIR}/.novel-forge/novel-forge" || return 1
  chmod +x "${NF_NOVELS_DIR}/.novel-forge/novel-forge" || return 1

  local dep installed
  for dep in platform notify intake lifecycle findings untrusted ledger confirm promotion; do
    sed_i "s|source \"\${SCRIPT_DIR}/${dep}.sh\"|source \"${NF_NOVELS_DIR}/.novel-forge/${dep}.sh\"|" \
      "${NF_NOVELS_DIR}/.novel-forge/watcher.sh" || return 1
    sed_i "s|source \"\${SCRIPT_DIR}/${dep}.sh\"|source \"${NF_NOVELS_DIR}/.novel-forge/${dep}.sh\"|" \
      "${NF_NOVELS_DIR}/.novel-forge/novel-forge" || return 1
    sed_i "s|source \"\${SCRIPT_DIR}/${dep}.sh\"|source \"${NF_NOVELS_DIR}/.novel-forge/${dep}.sh\"|" \
      "${NF_NOVELS_DIR}/.novel-forge/health_probe.sh" || return 1
  done
  chmod +x "${NF_NOVELS_DIR}/.novel-forge/novel-forge" || return 1

  for installed in watcher.sh novel-forge health_probe.sh; do
    if grep -q 'SCRIPT_DIR}/' "${NF_NOVELS_DIR}/.novel-forge/${installed}"; then
      log_error "The installed ${installed} still refers to its source directory."
      log_error "Every dependency must be rewritten to an absolute path."
      return 1
    fi
  done

  # The intake transaction stages work in tmp/, publishes into ready/, and
  # moves failures to quarantine/. Each drop is also archived before it is
  # opened, so the author's original file survives any failure.
  mkdir -p \
    "${NF_INBOX_TMP_DIR}" \
    "${NF_INBOX_READY_DIR}" \
    "${NF_INBOX_QUARANTINE_DIR}" \
    "${NF_ARCHIVE_DIR}" \
    "$(dirname "${NF_LOCK_PATH}")" || return 1

  log_ok "Watcher installed at ${watcher_bin}"
  log_ok "Author command installed at ${author_bin}"
  echo ""
}

# ─── Step 8: Background Services ───────────────────────────────────────────

install_services() {
  log_info "Step 8/8: Setting up background services..."

  if [[ "$NF_SERVICE_MANAGER" == "systemd" ]]; then
    install_systemd_services || return 1
  elif [[ "$NF_SERVICE_MANAGER" == "launchd" ]]; then
    install_launchd_services || return 1
  fi

  echo ""
}

install_systemd_services() {
  mkdir -p "${NF_SERVICE_DIR}" || return 1

  # Watcher service — stays a per-login systemd --user unit; the watcher is
  # not converted by enforce-canon-os-boundary (it performs intake and runs
  # the ACL normaliser, both of which require the author's own authority;
  # see lib/watcher.sh's own file header).
  local watcher_unit="${NF_SERVICE_DIR}/novel-forge-watcher.service"
  cp "${SCRIPT_DIR}/services/novel-forge-watcher.service" "$watcher_unit" || return 1
  sed_i "s|NF_NOVELS_DIR=%h/novels|NF_NOVELS_DIR=${NF_NOVELS_DIR}|" "$watcher_unit" || return 1
  sed_i "s|NF_DROPZONE=%h/DropZone|NF_DROPZONE=${NF_DROPZONE}|" "$watcher_unit" || return 1
  sed_i "s|NF_OPENCODE_PORT=4096|NF_OPENCODE_PORT=${NF_OPENCODE_PORT}|" "$watcher_unit" || return 1
  log_ok "Watcher systemd unit written"

  systemctl --user daemon-reload || return 1
  systemctl --user enable novel-forge-watcher.service || return 1

  install_opencode_systemd_service || return 1
  log_ok "Services enabled; verification will start and check them"
}

# enforce-canon-os-boundary Tasks 3.1/3.2/3.4: the managed OpenCode service
# is a system unit under /etc/systemd/system, not a per-login
# `systemctl --user` unit, so writing, enabling, starting, stopping, and
# restarting it all require administrator privilege — the accepted,
# disclosed cost of running it as the service account rather than the
# author. Every path substituted into the unit is the author's literal,
# already-resolved absolute path (see services/novel-forge-opencode.service's
# own header for why `%h` cannot be used once `User=` names the account) —
# except Environment=HOME=, which is deliberately the service account's own
# home (NF_SERVICE_ACCOUNT_HOME), not the author's; see that same file's
# header comment on __AGENT_HOME__ for why HOME is the one substitution
# here that must never be the author's path.
install_opencode_systemd_service() {
  local unit="${NF_OPENCODE_SERVICE_DIR}/novel-forge-opencode.service"
  local staged="${NF_CONFIG_DIR}/novel-forge-opencode.service.$$"
  local account="$NF_SERVICE_ACCOUNT_NAME"
  local serve_command

  nf_detect_opencode_serve_command "$NF_OPENCODE" || {
    log_error "Could not determine how to start ${NF_OPENCODE} headlessly: ${NF_OPENCODE_SERVE_COMMAND_FAIL_DETAIL}"
    return 1
  }
  serve_command="$NF_OPENCODE_SERVE_COMMAND"

  mkdir -p "${NF_CONFIG_DIR}" || return 1
  cp "${SCRIPT_DIR}/services/novel-forge-opencode.service" "$staged" || return 1
  sed_i "s|__SERVICE_ACCOUNT__|${account}|g" "$staged" || { rm -f "$staged"; return 1; }
  sed_i "s|__NOVELS_DIR__|${NF_NOVELS_DIR}|g" "$staged" || { rm -f "$staged"; return 1; }
  sed_i "s|__HOME__|${HOME}|g" "$staged" || { rm -f "$staged"; return 1; }
  sed_i "s|__AGENT_HOME__|${NF_SERVICE_ACCOUNT_HOME}|g" "$staged" || { rm -f "$staged"; return 1; }
  sed_i "s|__HEALTH_LOG__|${NF_HEALTH_LOG_FILE}|g" "$staged" || { rm -f "$staged"; return 1; }
  sed_i "s|__OPENCODE_SERVE_COMMAND__|${serve_command}|g" "$staged" || { rm -f "$staged"; return 1; }
  sed_i "s|--port 4096|--port ${NF_OPENCODE_PORT}|" "$staged" || { rm -f "$staged"; return 1; }
  # The template's binary path is the literal default; rewritten further
  # only when the author's actual binary lives somewhere else, exactly as
  # this unit already did for %h before Task 3.2 replaced it with a literal
  # home.
  if [[ "$NF_OPENCODE" != "${HOME}/.opencode/bin/opencode" ]]; then
    sed_i "s|${HOME}/.opencode/bin/opencode|${NF_OPENCODE}|g" "$staged" || { rm -f "$staged"; return 1; }
    sed_i "s|Environment=PATH=${HOME}/.opencode/bin:|Environment=PATH=$(dirname "${NF_OPENCODE}"):|" \
      "$staged" || { rm -f "$staged"; return 1; }
  fi

  nf_sa_priv mkdir -p "$NF_OPENCODE_SERVICE_DIR" || { rm -f "$staged"; return 1; }
  nf_sa_priv cp "$staged" "$unit" || { rm -f "$staged"; return 1; }
  rm -f "$staged"
  nf_sa_priv chown root:root "$unit" || return 1
  nf_sa_priv chmod 644 "$unit" || return 1

  nf_sa_priv systemctl daemon-reload || return 1
  nf_sa_priv systemctl enable novel-forge-opencode.service || return 1
  log_ok "OpenCode systemd unit written at ${unit} (system-level; User=${account})"
}

install_launchd_services() {
  write_watcher_launchd_plist || return 1

  if ! launchctl list com.novel-forge.watcher > /dev/null 2>&1; then
    launchctl load "${NF_SERVICE_DIR}/com.novel-forge.watcher.plist" || return 1
  fi

  install_opencode_launchd_daemon || return 1
  log_info "OpenCode web UI: http://localhost:${NF_OPENCODE_PORT}"
}

# Watcher only — stays a per-user LaunchAgent; the watcher is not converted
# by enforce-canon-os-boundary (see install_systemd_services()'s identical
# note for the Linux side).
write_watcher_launchd_plist() {
  mkdir -p "${NF_SERVICE_DIR}" || return 1
  mkdir -p "${HOME}/Library/Logs" || return 1

  local watcher_plist="${NF_SERVICE_DIR}/com.novel-forge.watcher.plist"
  sed "s|__HOME__|${HOME}|g" "${SCRIPT_DIR}/services/com.novel-forge.watcher.plist" > "$watcher_plist" || return 1
  sed_i "s|${HOME}/DropZone|${NF_DROPZONE}|g" "$watcher_plist" || return 1
  sed_i "s|${HOME}/novels|${NF_NOVELS_DIR}|g" "$watcher_plist" || return 1
  sed_i "s|<string>4096</string>|<string>${NF_OPENCODE_PORT}</string>|g" "$watcher_plist" || return 1
  log_ok "Watcher launchd plist written"
}

# enforce-canon-os-boundary Tasks 3.3/3.4: the managed OpenCode service is a
# LaunchDaemon under /Library/LaunchDaemons (the privileged system domain —
# UserName/GroupName are only honoured there, launchd.plist(5)), not a
# per-user LaunchAgent. launchd refuses to load a system daemon plist that
# is not root-owned and mode 644 (confirmed against launchd.plist(5) and
# Apple's own "Creating Launch Daemons and Agents" guide while building
# this), so every step below runs through nf_sa_priv.
write_opencode_launchd_daemon_plist() {
  local staged="${NF_CONFIG_DIR}/com.novel-forge.opencode.plist.$$"
  local daemon="${NF_OPENCODE_SERVICE_DIR}/com.novel-forge.opencode.plist"
  local account="$NF_SERVICE_ACCOUNT_NAME"
  local serve_command

  nf_detect_opencode_serve_command "$NF_OPENCODE" || {
    log_error "Could not determine how to start ${NF_OPENCODE} headlessly: ${NF_OPENCODE_SERVE_COMMAND_FAIL_DETAIL}"
    return 1
  }
  serve_command="$NF_OPENCODE_SERVE_COMMAND"

  mkdir -p "${NF_CONFIG_DIR}" || return 1
  sed "s|__HOME__|${HOME}|g" "${SCRIPT_DIR}/services/com.novel-forge.opencode.plist" > "$staged" || return 1
  sed_i "s|__SERVICE_ACCOUNT__|${account}|g" "$staged" || { rm -f "$staged"; return 1; }
  sed_i "s|__NOVELS_DIR__|${NF_NOVELS_DIR}|g" "$staged" || { rm -f "$staged"; return 1; }
  sed_i "s|__AGENT_HOME__|${NF_SERVICE_ACCOUNT_HOME}|g" "$staged" || { rm -f "$staged"; return 1; }
  sed_i "s|__HEALTH_LOG__|${NF_HEALTH_LOG_FILE}|g" "$staged" || { rm -f "$staged"; return 1; }
  sed_i "s|__OPENCODE_SERVE_COMMAND__|${serve_command}|g" "$staged" || { rm -f "$staged"; return 1; }
  sed_i "s|--port 4096|--port ${NF_OPENCODE_PORT}|g" "$staged" || { rm -f "$staged"; return 1; }
  # The template's binary path is the literal default; rewritten further
  # only when the author's actual binary lives somewhere else, exactly as
  # this plist already did before this task.
  if [[ "$NF_OPENCODE" != "${HOME}/.opencode/bin/opencode" ]]; then
    sed_i "s|${HOME}/.opencode/bin/opencode|${NF_OPENCODE}|g" "$staged" || { rm -f "$staged"; return 1; }
  fi

  nf_sa_priv mkdir -p "$NF_OPENCODE_SERVICE_DIR" || { rm -f "$staged"; return 1; }
  nf_sa_priv cp "$staged" "$daemon" || { rm -f "$staged"; return 1; }
  rm -f "$staged"
  nf_sa_priv chown root:wheel "$daemon" || return 1
  nf_sa_priv chmod 644 "$daemon" || return 1
  log_ok "OpenCode launchd daemon plist written at ${daemon} (system domain; UserName=${account})"
}

install_opencode_launchd_daemon() {
  local label="com.novel-forge.opencode"
  local daemon="${NF_OPENCODE_SERVICE_DIR}/${label}.plist"

  write_opencode_launchd_daemon_plist || return 1
  if ! nf_sa_priv launchctl list "$label" > /dev/null 2>&1; then
    nf_sa_priv launchctl load "$daemon" || return 1
  fi
}

# This migration step is scoped to the watcher only. The opencode plist it
# used to also rewrite had its on-disk template replaced entirely by
# enforce-canon-os-boundary Task 3.3 (per-user LaunchAgent -> system
# LaunchDaemon), so there is no longer an "old-shaped" template to write
# into the still-per-user path a not-yet-migrated install runs its opencode
# service from. Converting that install to the new system-level unit is
# nf_migrate_opencode_service_to_system_account() below (Task Group 11),
# called from lib/migrations.sh's migrate_0_11_0_enforce_canon_os_boundary,
# not this function.
nf_migrate_launchd_secret_loading() {
  local plist

  [[ "$NF_SERVICE_MANAGER" == launchd ]] || return 0
  plist="${NF_SERVICE_DIR}/com.novel-forge.watcher.plist"
  [[ -f "$plist" ]] || return 0

  write_watcher_launchd_plist || return 1
  if launchctl list com.novel-forge.watcher > /dev/null 2>&1; then
    launchctl unload "$plist" || return 1
  fi
}

# enforce-canon-os-boundary Task 11.12: converts an existing install's
# opencode service from the legacy per-login unit to the system-level,
# service-account-owned one. Order is load-bearing, not incidental: stop the
# prior service first (so nothing is running under two identities at once),
# install and enable the new system unit, verify it actually starts and
# passes the startup health probe (nf_verify_managed_services — the same
# verification fresh_install()/run_repair() already rely on, which starts
# the unit and checks it is active), and only once that verification passes
# remove the prior unit file. Removing the old file before the new one is
# proven to work would leave an install with neither a running legacy
# service nor a confirmed-working new one if the new unit failed to start.
#
# Idempotent: once the system-level unit is already on disk and the legacy
# one is already gone, this returns immediately without touching anything,
# so re-running the migration (Task 11.15) or resuming it after an
# interruption mid-conversion (Task 11.14) never re-stops an
# already-stopped legacy unit or re-verifies a service this step already
# confirmed healthy in a prior run.
nf_migrate_opencode_service_to_system_account() {
  local legacy new_present=false legacy_present=false

  case "$NF_SERVICE_MANAGER" in
    systemd)
      legacy="${NF_SERVICE_DIR}/novel-forge-opencode.service"
      [[ -e "${NF_OPENCODE_SERVICE_DIR}/novel-forge-opencode.service" ]] && new_present=true
      [[ -e "$legacy" ]] && legacy_present=true
      [[ "$new_present" == true && "$legacy_present" == false ]] && return 0

      if [[ "$legacy_present" == true ]] && systemctl --user is-active --quiet novel-forge-opencode.service 2> /dev/null; then
        systemctl --user disable --now novel-forge-opencode.service || return 1
      fi
      install_opencode_systemd_service || return 1
      nf_verify_managed_services || return 1
      if [[ "$legacy_present" == true ]]; then
        rm -f "$legacy" || return 1
        command -v systemctl > /dev/null 2>&1 && { systemctl --user daemon-reload || return 1; }
      fi
      ;;
    launchd)
      legacy="${NF_SERVICE_DIR}/com.novel-forge.opencode.plist"
      [[ -e "${NF_OPENCODE_SERVICE_DIR}/com.novel-forge.opencode.plist" ]] && new_present=true
      [[ -e "$legacy" ]] && legacy_present=true
      [[ "$new_present" == true && "$legacy_present" == false ]] && return 0

      if [[ "$legacy_present" == true ]] && launchctl list com.novel-forge.opencode > /dev/null 2>&1; then
        launchctl unload "$legacy" || return 1
      fi
      install_opencode_launchd_daemon || return 1
      nf_verify_managed_services || return 1
      [[ "$legacy_present" == true ]] && { rm -f "$legacy" || return 1; }
      ;;
    *)
      return 0
      ;;
  esac

  log_ok "Migrated the managed OpenCode service to the system-level, ${NF_SERVICE_ACCOUNT_NAME}-owned unit."
}

# ─── Completion ─────────────────────────────────────────────────────────────

NF_SELF_DESTRUCT_DIR=""

remove_installer_dir() {
  [[ -n "${NF_SELF_DESTRUCT_DIR}" ]] || return 0
  rm -rf -- "${NF_SELF_DESTRUCT_DIR}"
}

is_removable_installer_dir() {
  local dir="${1%/}"

  [[ -n "$dir" && "$dir" != "/" ]] || return 1
  [[ "${HOME%/}/" != "${dir}/"* ]] || return 1
  [[ -f "${dir}/setup.sh" ]] || return 1
  [[ -f "${dir}/lib/platform.sh" ]] || return 1
  [[ -d "${dir}/templates" ]] || return 1
}

finish() {
  echo ""
  echo "╔══════════════════════════════════════════════╗"
  echo "║       Novel Forge — Setup Complete!          ║"
  echo "╚══════════════════════════════════════════════╝"
  echo ""
  log_ok "Your novels repository: ${NF_NOVELS_DIR}"
  log_ok "Drop zone for manuscripts: ${NF_DROPZONE}"
  log_ok "OpenCode web UI: http://localhost:${NF_OPENCODE_PORT}"
  if [[ "$NF_WITH_GRAPHITI" == true ]]; then
    log_info "OPENAI_API_KEY: ${NF_OPENAI_SECRET_STATUS}"
  fi
  echo ""
  log_info "HOW TO USE:"
  echo ""
  echo "  1. Export your novel chapters from Word as .docx files"
  echo "  2. Put them in a .zip file"
  echo "  3. Drop the .zip in ${NF_DROPZONE}/"
  echo "  4. Open http://localhost:${NF_OPENCODE_PORT} in your browser"
  echo "  5. The AI will process your chapters and check for continuity issues"
  echo ""
  log_info "The file watcher and OpenCode server run automatically in the background."
  log_info "They start when you log in and restart if they crash."
  echo ""

  echo ""
  if ! is_removable_installer_dir "${SCRIPT_DIR}"; then
    log_info "Installer files are at ${SCRIPT_DIR}"
    return 0
  fi

  log_info "The installer files in ${SCRIPT_DIR} are no longer needed."
  log_info "You can safely delete them to save space."
  if prompt_yes_no "Delete the novel-forge installer directory now?"; then
    NF_SELF_DESTRUCT_DIR="${SCRIPT_DIR}"
    trap remove_installer_dir EXIT
    log_info "The installer directory will be removed when this script exits."
  else
    log_info "Keeping installer at ${SCRIPT_DIR}"
    log_info "Delete it anytime with: rm -rf ${SCRIPT_DIR}"
  fi
}

# ─── Install state dispatch ─────────────────────────────────────────────────

resolve_novels_dir() {
  local recorded

  [[ "${NF_NOVELS_DIR_EXPLICIT}" == true ]] && return 0
  recorded="$(marker_get "novels_dir")" || return 0
  [[ -n "$recorded" ]] || return 0

  NF_NOVELS_DIR="$recorded"
}

describe_install_state() {
  case "$1" in
    absent)   echo "no existing installation" ;;
    legacy)   echo "an installation from before version markers existed" ;;
    partial)  echo "an incomplete installation" ;;
    outdated) echo "an installation at version $(installed_version)" ;;
    current)  echo "an installation already at version ${NF_FRAMEWORK_VERSION}" ;;
    newer)    echo "an installation at version $(installed_version), newer than this installer" ;;
    *)        echo "an installation this installer cannot classify" ;;
  esac
}

report_install_state() {
  local state="$1" path

  log_info "Novels directory: ${NF_NOVELS_DIR}"
  log_info "This installer provides version ${NF_FRAMEWORK_VERSION}"
  log_info "Detected: $(describe_install_state "$state")"

  if marker_exists; then
    log_info "Evidence: install marker at ${NF_INSTALL_MARKER}"
  else
    log_info "Evidence: no install marker; classified by which components are present"
    log_info "  $(installed_component_count "${NF_NOVELS_DIR}") of $(total_component_count "${NF_NOVELS_DIR}") components present"
    while IFS= read -r path; do
      [[ -n "$path" ]] || continue
      log_info "  missing: ${path}"
    done <<< "$(missing_components "${NF_NOVELS_DIR}")"
  fi
}

record_install_metadata() {
  local preserve_installed_at="${1:-false}"
  local path sum

  if [[ "$preserve_installed_at" == true ]] && marker_exists; then
    marker_set "framework_version" "${NF_FRAMEWORK_VERSION}" || return 1
  else
    marker_record_install "${NF_FRAMEWORK_VERSION}" || return 1
  fi
  nf_deploy_summary || return 1
  marker_set "novels_dir" "${NF_NOVELS_DIR}" || return 1
  marker_set "dropzone" "${NF_DROPZONE}" || return 1
  marker_set "opencode_port" "${NF_OPENCODE_PORT}" || return 1
  marker_set "with_graphiti" "${NF_WITH_GRAPHITI}" || return 1
  marker_set "pin_graphiti" "${NF_GRAPHITI_REF}" || return 1
  marker_set "pin_falkordb" "${NF_FALKORDB_IMAGE}" || return 1
  marker_set "pin_uv" "${NF_UV_VERSION}" || return 1
  marker_set "pin_docker_installer" "${NF_DOCKER_INSTALL_REF}" || return 1
  marker_set "pin_validator" "${NF_VALIDATOR_VERSION}" || return 1
  path="${HOME}/.local/bin/novel-forge-watcher"
  if [[ -f "$path" ]]; then
    sum="$(nf_sha256 "$path")" || return 1
    marker_set "owned_watcher_launcher_sha256" "$sum" || return 1
  fi
  path="${HOME}/.local/bin/novel-forge"
  if [[ -f "$path" ]]; then
    sum="$(nf_sha256 "$path")" || return 1
    marker_set "owned_author_launcher_sha256" "$sum" || return 1
  fi
  if [[ -f "$NF_VALIDATOR_BIN" ]]; then
    sum="$(nf_sha256 "$NF_VALIDATOR_BIN")" || return 1
    marker_set "owned_validator_sha256" "$sum" || return 1
  fi
  if [[ "$NF_GRAPHITI_CREATED" == true ]]; then
    marker_set "owned_graphiti_dir" "${NF_GRAPHITI_DIR}" || return 1
    marker_set "owned_graphiti_token" "${NF_GRAPHITI_OWNER_TOKEN}" || return 1
  fi
  marker_unset "failed_migration" || return 1
}

fresh_install() {
  preflight
  resolve_optional_components
  install_system_deps
  nf_service_account_provision || return 1
  install_validator
  if [[ "$NF_WITH_GRAPHITI" == true ]]; then
    install_docker_falkordb
    install_uv
  fi
  install_mcp_servers
  configure_api_keys
  setup_novels_repo
  nf_capture_fresh_install_metadata_baseline || return 1
  nf_service_account_apply_acls || return 1
  nf_service_account_stage_opencode_credential || return 1
  install_watcher
  install_services
  if ! run_install_verification; then
    # Withdraw only the keys that would make this look like a finished
    # install. The marker also carries the ownership tokens for the service
    # account, its groups and its state directory, all created earlier in
    # this function; deleting the file outright would strand those on the
    # machine with nothing left to prove they are ours to remove.
    marker_unset "framework_version" || return 1
    marker_unset "installed_at" || return 1
    return 1
  fi
  install_opencode_json
  nf_cleanup_shell_secrets
  record_install_metadata || return 1
  finish
}

run_upgrade() {
  local state="$1"

  restore_optional_component_selection || return 1
  install_system_deps || return 1
  nf_migrate_launchd_secret_loading || {
    log_error "Upgrade stopped before shell configuration cleanup because launchd agents could not be rewritten."
    return 1
  }
  nf_import_shell_secrets || return 1
  if [[ "$NF_SERVICE_MANAGER" == launchd &&
        -f "${NF_SERVICE_DIR}/com.novel-forge.opencode.plist" ]]; then
    nf_verify_managed_services || return 1
    nf_load_service_environment || return 1
  fi
  nf_cleanup_shell_secrets || return 1
  log_ok "Services and credentials read only from the protected Novel Forge secret store"

  if ! upgrade_install "$state"; then
    log_error "Upgrade stopped. Your installation was left at version $(installed_version)."
    log_error "Nothing after the failed step was applied."
    return 1
  fi

  refresh_pinned_validator || return 1
  marker_set "novels_dir" "${NF_NOVELS_DIR}"

  if [[ "${NF_MIGRATIONS_APPLIED}" -eq 0 ]]; then
    log_ok "Already at version ${NF_FRAMEWORK_VERSION}. No upgrade steps were needed."
    return 0
  fi

  marker_set "upgraded_at" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  log_ok "Upgraded to version ${NF_FRAMEWORK_VERSION} (${NF_MIGRATIONS_APPLIED} step(s) applied)"
  log_info "No prose was rewritten. Any front matter a migration changed is reported above."
  nf_deploy_summary
}

nf_repository_framework_needs_repair() {
  local source relative skill tmpl

  for source in "${NF_PAYLOAD_DIR}/AGENTS.md" "${NF_PAYLOAD_DIR}/AI Prompt.md"; do
    relative="$(basename "$source")"
    [[ -f "${NF_NOVELS_DIR}/${relative}" ]] || return 0
    cmp -s "$source" "${NF_NOVELS_DIR}/${relative}" || return 0
  done
  [[ -f "${NF_NOVELS_DIR}/opencode.json" ]] || return 0
  [[ -f "${NF_NOVELS_DIR}/.gitignore" ]] || return 0
  cmp -s "${SCRIPT_DIR}/.gitignore" "${NF_NOVELS_DIR}/.gitignore" || return 0
  relative=".opencode/references/narrative-patterns.md"
  [[ -f "${NF_NOVELS_DIR}/${relative}" ]] || return 0
  cmp -s "${NF_PAYLOAD_DIR}/references/narrative-patterns.md" \
    "${NF_NOVELS_DIR}/${relative}" || return 0

  for skill in "${NF_PAYLOAD_DIR}"/skills/*/SKILL.md; do
    [[ -f "$skill" ]] || continue
    relative=".opencode/skills/$(basename "$(dirname "$skill")")/SKILL.md"
    [[ -f "${NF_NOVELS_DIR}/${relative}" ]] || return 0
    cmp -s "$skill" "${NF_NOVELS_DIR}/${relative}" || return 0
  done
  for tmpl in "${NF_PAYLOAD_DIR}"/*.tmpl; do
    [[ -f "$tmpl" ]] || continue
    relative=".novel-forge/templates/$(basename "$tmpl")"
    [[ -f "${NF_NOVELS_DIR}/${relative}" ]] || return 0
    cmp -s "$tmpl" "${NF_NOVELS_DIR}/${relative}" || return 0
  done
  return 1
}

nf_watcher_install_needs_repair() {
  local dep recorded current

  [[ -x "${HOME}/.local/bin/novel-forge-watcher" ]] || return 0
  [[ -x "${HOME}/.local/bin/novel-forge" ]] || return 0
  recorded="$(marker_get owned_watcher_launcher_sha256)" || return 0
  current="$(nf_sha256 "${HOME}/.local/bin/novel-forge-watcher")" || return 0
  [[ "$current" == "$recorded" ]] || return 0
  recorded="$(marker_get owned_author_launcher_sha256)" || return 0
  current="$(nf_sha256 "${HOME}/.local/bin/novel-forge")" || return 0
  [[ "$current" == "$recorded" ]] || return 0
  [[ -f "${NF_NOVELS_DIR}/.novel-forge/watcher.sh" ]] || return 0
  [[ -x "${NF_NOVELS_DIR}/.novel-forge/novel-forge" ]] || return 0
  [[ -f "${NF_NOVELS_DIR}/.novel-forge/health_probe.sh" ]] || return 0
  for dep in platform notify intake promotion confirm untrusted ledger findings lifecycle; do
    [[ -f "${NF_NOVELS_DIR}/.novel-forge/${dep}.sh" ]] || return 0
    cmp -s "${SCRIPT_DIR}/lib/${dep}.sh" \
      "${NF_NOVELS_DIR}/.novel-forge/${dep}.sh" || return 0
  done
  bash -n "${NF_NOVELS_DIR}/.novel-forge/watcher.sh" || return 0
  bash -n "${NF_NOVELS_DIR}/.novel-forge/novel-forge" || return 0
  bash -n "${NF_NOVELS_DIR}/.novel-forge/health_probe.sh" || return 0
  grep -q 'SCRIPT_DIR}/' "${NF_NOVELS_DIR}/.novel-forge/watcher.sh" && return 0
  grep -q 'SCRIPT_DIR}/' "${NF_NOVELS_DIR}/.novel-forge/novel-forge" && return 0
  grep -q 'SCRIPT_DIR}/' "${NF_NOVELS_DIR}/.novel-forge/health_probe.sh" && return 0
  return 1
}

run_repair() {
  local framework_missing=false watcher_missing=false

  log_info "Verifying components and repairing only what is missing or broken."
  restore_optional_component_selection || return 1
  run_preflight_checks || return 1
  resolve_optional_components || return 1
  install_system_deps || return 1
  nf_service_account_provision || return 1
  if [[ "$NF_WITH_GRAPHITI" == true ]]; then
    install_docker_falkordb || return 1
    install_uv || return 1
  fi
  install_mcp_servers || return 1
  configure_api_keys || return 1

  if ! check_validator_install; then
    install_validator || return 1
  else
    log_ok "Manuscript validator already verified"
  fi

  nf_repository_framework_needs_repair && framework_missing=true
  if [[ "$framework_missing" == true ]]; then
    setup_novels_repo || return 1
  fi

  nf_watcher_install_needs_repair && watcher_missing=true
  if [[ "$watcher_missing" == true ]]; then
    install_watcher || return 1
  fi

  # Defensively captured here too (the function itself is guarded to run
  # once): a repair of an install that somehow never captured its baseline
  # must not be the first thing to grant an ACL against unrecorded state.
  nf_capture_fresh_install_metadata_baseline || return 1
  nf_service_account_apply_acls || return 1
  nf_service_account_stage_opencode_credential || return 1

  install_services || return 1
  run_install_verification || return 1
  install_opencode_json || return 1
  nf_cleanup_shell_secrets || return 1
  record_install_metadata true || return 1
  log_ok "Repair complete"
}

uninstall_list_targets() {
  log_info "Novel Forge will remove these framework targets if present:"
  case "$NF_SERVICE_MANAGER" in
    systemd)
      log_info "  ${NF_SERVICE_DIR}/novel-forge-watcher.service"
      log_info "  ${NF_SERVICE_DIR}/novel-forge-opencode.service (legacy per-login unit, if present)"
      log_info "  ${NF_OPENCODE_SERVICE_DIR}/novel-forge-opencode.service (system unit, administrator privilege required)"
      ;;
    launchd)
      log_info "  ${NF_SERVICE_DIR}/com.novel-forge.watcher.plist"
      log_info "  ${NF_SERVICE_DIR}/com.novel-forge.opencode.plist (legacy per-user agent, if present)"
      log_info "  ${NF_OPENCODE_SERVICE_DIR}/com.novel-forge.opencode.plist (system daemon, administrator privilege required)"
      ;;
  esac
  log_info "  ${NF_HEALTH_STATUS_DIR} (heartbeat and log output)"
  log_info "  ${NF_SERVICE_ACCOUNT_NAME} service account, its groups, and its state directory (owned only; restores recorded ACLs and ownership first)"
  log_info "  ${HOME}/.local/bin/novel-forge-watcher"
  log_info "  ${HOME}/.local/bin/novel-forge"
  log_info "  ${HOME}/.local/bin/novel-forge-validator"
  log_info "  ${NF_GRAPHITI_DIR}"
  log_info "  ${NF_LEGACY_WRITERS_WORKSHOP_DIR} (legacy owned checkout only)"
  log_info "  FalkorDB container labeled ${NF_FALKORDB_LABEL}"
  log_info "  ${NF_INSTALL_MARKER}"
  if [[ "$NF_REMOVE_NOVELS" == true ]]; then
    log_warn "  ${NF_NOVELS_DIR} (explicitly requested, including all author content)"
  else
    log_info "  Preserved: ${NF_NOVELS_DIR} and all author content"
  fi
}

# enforce-canon-os-boundary Task 3.4: the system-level opencode unit/daemon
# needs administrator privilege to stop and remove, same as installing or
# restarting it; the per-user units (the watcher, always; opencode, only on
# an install Task Group 11 has not yet migrated) need none, exactly as
# before this change.
uninstall_services() {
  local service path

  case "$NF_SERVICE_MANAGER" in
    systemd | launchd) : ;;
    *) return 0 ;; # preserves the existing "NF_SERVICE_MANAGER=none is a no-op" test convention
  esac

  case "$NF_SERVICE_MANAGER" in
    systemd)
      for service in novel-forge-watcher.service novel-forge-opencode.service; do
        path="${NF_SERVICE_DIR}/${service}"
        if [[ -e "$path" ]]; then
          systemctl --user disable --now "$service" || return 1
          rm -f "$path" || return 1
        fi
      done
      if command -v systemctl > /dev/null 2>&1; then
        systemctl --user daemon-reload || return 1
      fi

      path="${NF_OPENCODE_SERVICE_DIR}/novel-forge-opencode.service"
      if [[ -e "$path" ]]; then
        nf_sa_priv systemctl disable --now novel-forge-opencode.service || return 1
        nf_sa_priv rm -f "$path" || return 1
        nf_sa_priv systemctl daemon-reload || return 1
      fi
      ;;
    launchd)
      for service in com.novel-forge.watcher com.novel-forge.opencode; do
        path="${NF_SERVICE_DIR}/${service}.plist"
        if [[ -e "$path" ]]; then
          if launchctl list "$service" > /dev/null 2>&1; then
            launchctl unload "$path" || return 1
          fi
          rm -f "$path" || return 1
        fi
      done

      path="${NF_OPENCODE_SERVICE_DIR}/com.novel-forge.opencode.plist"
      if [[ -e "$path" ]]; then
        if nf_sa_priv launchctl list com.novel-forge.opencode > /dev/null 2>&1; then
          nf_sa_priv launchctl unload "$path" || return 1
        fi
        nf_sa_priv rm -f "$path" || return 1
      fi
      ;;
  esac

  # The status directory carries no ownership token the way the service
  # account, its groups, and its state directory do (Tasks 1.8-1.10): it is
  # out of scope for that mechanism, which Task Group 1 defined narrowly
  # around the account itself. A plain ownership check is this wave's
  # proportionate stand-in for "leave what we cannot prove we created
  # alone" — it still refuses to recurse into a path some other process
  # happens to own at the same name.
  if [[ -d "$NF_HEALTH_STATUS_DIR" ]]; then
    if [[ "$(nf_file_owner_user "$NF_HEALTH_STATUS_DIR" 2> /dev/null)" == "$NF_SERVICE_ACCOUNT_NAME" ]]; then
      nf_sa_priv rm -rf -- "$NF_HEALTH_STATUS_DIR" || return 1
    else
      log_warn "Left ${NF_HEALTH_STATUS_DIR} in place because it is not owned by ${NF_SERVICE_ACCOUNT_NAME}."
    fi
  fi
}

uninstall_falkordb() {
  local container

  command -v docker > /dev/null 2>&1 || return 0
  container="$(framework_falkordb_container)" || return 1
  [[ -n "$container" ]] || return 0
  docker rm -f "$container" > /dev/null
}

# ─── Metadata Restoration (enforce-canon-os-boundary Tasks 12.2, 12.3) ──────
#
# `setfacl --set-file=-`/macOS's `chmod -N` + replay both *replace* a path's
# whole ACL rather than remove one named entry, so restoring from the exact
# text lib/metadata.sh captured both strips every grant this framework ever
# added (Task 12.2) and puts back whatever the author had before (Task
# 12.3) in the same step — there is no window where a path carries neither.
# A symlink is restored by ownership alone: Linux has no lchmod(2), so a
# symlink's permission bits are not independently settable, and it never
# carried an ACL of its own to begin with (lib/metadata.sh's own capture
# comment explains why); `chown -h` never follows it to its target.
# Routed through nf_sa_priv, not called directly: a path's recorded
# ancestors can include a directory the author never owned in the first
# place (an off-repository grant's ancestor chain can reach outside the
# author's home into root-owned territory, for example /var on the real
# NF_HEALTH_STATUS_DIR default), and restoring there needs exactly the
# privilege granting it there would have needed.
nf_acl_restore_linux() {
  local path="$1" acl="$2"

  if [[ -z "$acl" ]]; then
    nf_sa_priv setfacl -b "$path"
  else
    printf '%s\n' "$acl" | nf_sa_priv setfacl --set-file=- "$path"
  fi
}

# Unverified from this Linux development machine, the same caveat already
# recorded for every other macOS ACL branch in this codebase: `chmod -N`
# strips every existing ACE, then each recorded ACE line is replayed in
# recorded order. The lines are in `chmod +a`'s grammar because
# lib/platform.sh's nf_acl_text() removes the display index `ls -lde`
# prefixes them with; capturing through anything that leaves that index
# attached breaks every restoration here.
nf_acl_restore_macos() {
  local path="$1" acl="$2"
  local line

  # Replaying recorded entries on top of entries that are still present
  # produces a union of the two, which is a wider grant than was recorded,
  # so a strip that fails must fail the restoration rather than be stepped
  # over on the way to adding more.
  nf_sa_priv chmod -N "$path" || return 1
  [[ -z "$acl" ]] && return 0
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    nf_sa_priv chmod +a "$line" "$path" || return 1
  done <<< "$acl"
}

nf_restore_path_from_baseline() {
  local path="$NF_METADATA_READ_DECODED_PATH"
  local owner_user="$NF_METADATA_READ_OWNER_USER"
  local owner_group="$NF_METADATA_READ_OWNER_GROUP"
  local mode="$NF_METADATA_READ_MODE"
  local acl="$NF_METADATA_READ_ACL"
  local type="$NF_METADATA_READ_TYPE"

  [[ -e "$path" || -L "$path" ]] || return 0

  if [[ -n "$owner_user" && -n "$owner_group" ]]; then
    nf_sa_priv chown -h "${owner_user}:${owner_group}" "$path" || return 1
  fi

  [[ "$type" == "symlink" ]] && return 0

  if [[ "$NF_OS" == "linux" ]]; then
    nf_acl_restore_linux "$path" "$acl" || return 1
  else
    nf_acl_restore_macos "$path" "$acl" || return 1
  fi

  [[ -n "$mode" ]] && { nf_sa_priv chmod "$mode" "$path" || return 1; }
}

# Reads lib/metadata.sh's own baseline file (never re-derives its format)
# and restores every recorded path, continuing past a single path's failure
# so one unreadable or already-gone entry does not abandon the rest of the
# repository in a half-restored state — the same partial-but-honest
# pattern nf_metadata_capture_paths() itself uses.
uninstall_restore_protected_metadata() {
  local line restored=0 failed=0

  [[ -f "$NF_METADATA_BASELINE_FILE" ]] || return 0

  if ! nf_metadata_verify_integrity "$NF_METADATA_BASELINE_FILE"; then
    log_error "Cannot restore pre-install ownership and ACL state: ${NF_METADATA_FAIL_REASON} (${NF_METADATA_FAIL_DETAIL})."
    log_error "Leaving every ACL grant and ownership change exactly as installed rather than restoring from an unreadable record."
    return 1
  fi

  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    if ! nf_metadata_read_entry "$line"; then
      log_warn "Could not read a metadata baseline record; leaving the corresponding path untouched."
      failed=1
      continue
    fi
    if nf_restore_path_from_baseline; then
      restored=$((restored + 1))
    else
      log_warn "Could not restore ${NF_METADATA_READ_DECODED_PATH} to its recorded ownership and ACL state."
      failed=1
    fi
  done < "$NF_METADATA_BASELINE_FILE"

  log_ok "Restored pre-install ownership, mode, and ACL state for ${restored} path(s)."
  [[ $failed -eq 0 ]]
}

# ─── Service Account Removal (enforce-canon-os-boundary Task 12.4) ─────────
#
# Deletion lives here, not in lib/service_account.sh, which this wave does
# not own; it reuses that file's read-only ownership-proof functions
# (nf_sa_verify_account_owned/_group_owned/_state_dir_owned) exactly as
# nf_service_account_ensure() does for hardening, applying the identical
# "verify, then act" rule to deletion instead. Every verification runs
# before anything is deleted, because deleting the account first would make
# a later nf_sa_verify_group_owned() call (which itself re-verifies the
# account) report the primary group as unowned purely because the account
# it needs to check against is already gone — not because the group itself
# ever stopped being Novel Forge's.
nf_sa_delete_account() {
  if [[ "$NF_OS" == "linux" ]]; then
    nf_sa_priv userdel "$1"
  else
    nf_sa_priv dscl . -delete "/Users/$1"
  fi
}

nf_sa_delete_group() {
  if [[ "$NF_OS" == "linux" ]]; then
    nf_sa_priv groupdel "$1"
  else
    nf_sa_priv dseditgroup -o delete "$1"
  fi
}

uninstall_service_account() {
  local account="$NF_SERVICE_ACCOUNT_NAME"
  local group="$NF_SERVICE_ACCOUNT_GROUP"
  local status_group="$NF_SERVICE_STATUS_GROUP"
  local state_dir="$NF_SERVICE_ACCOUNT_HOME"
  local account_owned=false primary_group_owned=false status_group_owned=false
  local state_dir_owned=false

  nf_sa_account_exists "$account" || return 0

  if nf_sa_verify_account_owned "$account"; then
    account_owned=true
    nf_sa_verify_group_owned "$group" owned_service_account_group_gid &&
      primary_group_owned=true
    nf_sa_verify_group_owned "$status_group" owned_service_status_group_gid &&
      status_group_owned=true
    nf_sa_verify_state_dir_owned "$state_dir" && state_dir_owned=true
  fi

  if [[ "$state_dir_owned" == true ]]; then
    nf_sa_priv rm -rf -- "$state_dir" || return 1
    log_ok "Removed service account state directory: ${state_dir}"
  elif [[ -e "$state_dir" ]]; then
    log_warn "Preserved ${state_dir} because Novel Forge cannot prove it created it."
  fi

  if [[ "$account_owned" == true ]]; then
    nf_sa_delete_account "$account" || return 1
    log_ok "Removed service account ${account}"
  else
    log_warn "Preserved service account ${account} because Novel Forge cannot prove it created it."
  fi

  if nf_sa_group_exists "$group"; then
    if [[ "$primary_group_owned" == true ]]; then
      nf_sa_delete_group "$group" || return 1
      log_ok "Removed group ${group}"
    else
      log_warn "Preserved group ${group} because Novel Forge cannot prove it created it."
    fi
  fi

  if nf_sa_group_exists "$status_group"; then
    if [[ "$status_group_owned" == true ]]; then
      nf_sa_delete_group "$status_group" || return 1
      log_ok "Removed group ${status_group}"
    else
      log_warn "Preserved group ${status_group} because Novel Forge cannot prove it created it."
    fi
  fi
}

uninstall_owned_directory() {
  local marker_key="$1"
  local token_key="$2"
  local path="$3"

  nf_withdraw_owned_directory "$marker_key" "$token_key" "$path"
}

uninstall_owned_file() {
  local marker_key="$1"
  local path="$2"
  local recorded current

  [[ -e "$path" ]] || return 0
  recorded="$(marker_get "$marker_key")" || {
    log_warn "Left ${path} in place because no installed checksum proves Novel Forge wrote it."
    return 0
  }
  current="$(nf_sha256 "$path")" || return 1
  if [[ "$current" != "$recorded" ]]; then
    log_warn "Left ${path} in place because its contents differ from the Novel Forge install record."
    return 0
  fi
  rm -f "$path" || return 1
}

uninstall_novels_repository() {
  local recorded

  [[ "$NF_REMOVE_NOVELS" == true ]] || return 0
  recorded="$(marker_get novels_dir)" || {
    log_warn "Left ${NF_NOVELS_DIR} in place because no installed novels path is recorded."
    return 0
  }
  if [[ "${recorded%/}" != "${NF_NOVELS_DIR%/}" ]]; then
    log_warn "Left ${NF_NOVELS_DIR} in place because the installer records ${recorded} as its novels repository."
    return 0
  fi
  case "${NF_NOVELS_DIR%/}" in
    ''|/|"${HOME%/}")
      log_error "Refusing unsafe novels repository removal target: ${NF_NOVELS_DIR}"
      return 1
      ;;
  esac
  rm -rf -- "$NF_NOVELS_DIR" || return 1
}

uninstall_framework() {
  uninstall_list_targets
  if ! prompt_yes_no "Remove the listed Novel Forge components?" n; then
    log_info "Uninstall cancelled. Nothing was removed."
    return 0
  fi

  uninstall_services || return 1
  uninstall_restore_protected_metadata || return 1
  uninstall_service_account || return 1
  uninstall_falkordb || return 1
  uninstall_owned_file owned_watcher_launcher_sha256 \
    "${HOME}/.local/bin/novel-forge-watcher" || return 1
  uninstall_owned_file owned_author_launcher_sha256 \
    "${HOME}/.local/bin/novel-forge" || return 1
  uninstall_owned_file owned_validator_sha256 "$NF_VALIDATOR_BIN" || return 1
  uninstall_owned_directory owned_graphiti_dir owned_graphiti_token \
    "$NF_GRAPHITI_DIR" || return 1
  uninstall_owned_directory owned_writers_workshop_dir owned_writers_workshop_token \
    "$NF_LEGACY_WRITERS_WORKSHOP_DIR" || return 1
  uninstall_novels_repository || return 1
  rm -f "$NF_INSTALL_MARKER" || return 1
  log_ok "Novel Forge framework components removed"
}

cmd_auto() {
  local state

  state="$(detect_install_state "${NF_NOVELS_DIR}")" || {
    report_install_state "$state"
    log_error "Cannot determine what is installed. Nothing was changed."
    log_error "Inspect ${NF_INSTALL_MARKER} and re-run with --status."
    return 1
  }

  report_install_state "$state"
  echo ""

  case "$state" in
    absent)
      fresh_install
      ;;
    legacy | outdated)
      log_info "Upgrading in place. Pass --repair instead to re-run every install step."
      run_upgrade "$state"
      ;;
    current)
      log_info "The installed version is current; verifying it and repairing any failed component."
      run_repair
      ;;
    partial)
      log_warn "Some components are missing, listed above."
      if prompt_yes_no "Complete the installation now?"; then
        run_repair
      else
        log_info "Nothing was changed. Re-run with --repair when ready."
      fi
      ;;
    newer)
      log_error "Refusing to downgrade. Use a matching or newer installer."
      return 1
      ;;
  esac
}

# ─── Main ───────────────────────────────────────────────────────────────────

main() {
  local state

  if [[ "$NF_REMOVE_NOVELS" == true && "$NF_ACTION" != uninstall ]]; then
    log_error "--remove-novels is valid only with --uninstall."
    return 1
  fi
  resolve_novels_dir

  case "${NF_ACTION}" in
    status)
      state="$(detect_install_state "${NF_NOVELS_DIR}")" || {
        report_install_state "$state"
        return 1
      }
      report_install_state "$state"
      ;;
    upgrade)
      state="$(detect_install_state "${NF_NOVELS_DIR}")" || {
        report_install_state "$state"
        return 1
      }
      report_install_state "$state"
      run_upgrade "$state"
      ;;
    repair)
      state="$(detect_install_state "${NF_NOVELS_DIR}")" || state=indeterminate
      report_install_state "$state"
      run_repair
      ;;
    verify)
      run_install_verification
      ;;
    uninstall)
      uninstall_framework
      ;;
    *)
      cmd_auto
      ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi
