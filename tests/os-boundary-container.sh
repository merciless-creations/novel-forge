#!/usr/bin/env bash
#
# Disposable Linux container wrapper for the OS-level write-prevention
# verification battery (enforce-canon-os-boundary Task 7.12).
#
# tests/verify-os-write-prevention.sh creates a real throwaway OS account,
# grants it real POSIX ACLs, and attempts real writes as its real UID. That
# is not something a contributor's own development machine should be asked
# to do by habit, and a shared CI worker should not be asked to do it
# without an easy way to discard whatever it touches. This script is the
# disposable environment: a throwaway container is built, the battery runs
# inside it as a real (non-root) author account with passwordless sudo —
# the same shape a GitHub-hosted ubuntu-latest runner already has — and the
# whole container is discarded afterward whether the battery passed or not.
#
# Usage: ./tests/os-boundary-container.sh

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="novel-forge-os-boundary:container"
CONTAINER="novel-forge-os-boundary-$$"

RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; NC=$'\033[0m'

cleanup() {
  docker rm --force "$CONTAINER" > /dev/null 2>&1 || true
}
trap cleanup EXIT

require_docker() {
  if ! command -v docker > /dev/null 2>&1; then
    echo "${RED}docker is required for this target.${NC}" >&2
    echo "Install Docker Engine: https://docs.docker.com/engine/install/" >&2
    exit 1
  fi
  if ! docker info > /dev/null 2>&1; then
    echo "${RED}docker is installed but not running or not permitted for this user.${NC}" >&2
    exit 1
  fi
}

build_image() {
  echo "Building ${IMAGE}..."
  docker build --quiet --tag "$IMAGE" \
    --file "${REPO_ROOT}/tests/container/os-boundary.Dockerfile" \
    "${REPO_ROOT}/tests/container" > /dev/null
}

start_container() {
  echo "Starting ${CONTAINER}..."
  docker run --detach --name "$CONTAINER" --privileged "$IMAGE" sleep infinity > /dev/null
}

copy_repo() {
  # The working tree, not HEAD, so this exercises what is about to be
  # committed, matching tests/container-install.sh's own reasoning.
  local bundle
  bundle="$(mktemp "${TMPDIR:-/tmp}/novel-forge-os-boundary-XXXXXX.tar")"
  ( cd "$REPO_ROOT" \
    && git ls-files --cached --others --exclude-standard -z \
       | xargs -0 tar --create --file "$bundle" )
  docker exec "$CONTAINER" mkdir -p /home/author/novel-forge
  docker cp "$bundle" "${CONTAINER}:/tmp/repo.tar"
  rm -f "$bundle"
  docker exec "$CONTAINER" tar --extract --file /tmp/repo.tar --directory /home/author/novel-forge
  docker exec "$CONTAINER" chown -R author:author /home/author/novel-forge
}

main() {
  require_docker
  build_image
  start_container
  copy_repo

  echo ""
  echo "Running the OS-level write-prevention battery inside the container..."
  local status=0
  docker exec --user author --workdir /home/author/novel-forge \
    --env "NF_OSBND_FALSIFY_GIT=${NF_OSBND_FALSIFY_GIT:-0}" \
    --env "NF_OSBND_FALSIFY_HEALTH_PROBE=${NF_OSBND_FALSIFY_HEALTH_PROBE:-0}" \
    "$CONTAINER" \
    bash ./tests/verify-os-write-prevention.sh || status=$?

  echo ""
  if [[ $status -eq 0 ]]; then
    echo "${GREEN}OS-level write-prevention battery passed.${NC}"
  else
    echo "${RED}OS-level write-prevention battery failed (exit ${status}).${NC}"
  fi
  return "$status"
}

main "$@"
