#!/usr/bin/env bats

load 'helpers/common'

setup() {
  nf_sandbox_setup
  NF_SETUP="${NF_REPO_ROOT}/setup.sh"
  NF_DOCKER_LOG="${NF_TEST_TMP}/docker.log"
  : > "$NF_DOCKER_LOG"
}

teardown() {
  nf_sandbox_teardown
}

@test "new FalkorDB publishes only on loopback with the pinned image and framework label" {
  run env HOME="$HOME" NF_TEST_SETUP="$NF_SETUP" NF_DOCKER_LOG="$NF_DOCKER_LOG" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    docker() { printf "%s\n" "$@" >> "$NF_DOCKER_LOG"; }
    create_falkordb_action
  '

  [ "$status" -eq 0 ] || {
    printf '%s\n' "$output" >&3
    false
  }
  grep -Fxq '127.0.0.1:6379:6379' "$NF_DOCKER_LOG"
  grep -Fxq 'com.novel-forge.component=falkordb' "$NF_DOCKER_LOG"
  grep -Fxq 'source=novel-forge-falkordb-data,target=/var/lib/falkordb/data' "$NF_DOCKER_LOG"
  grep -Fxq 'falkordb/falkordb:v4.22.6' "$NF_DOCKER_LOG"
  ! grep -Fxq '6379:6379' "$NF_DOCKER_LOG"
  ! grep -Eq ':(latest|edge)$' "$NF_DOCKER_LOG"
}

@test "a same-named unlabeled container is not selected as framework FalkorDB" {
  run env HOME="$HOME" NF_TEST_SETUP="$NF_SETUP" NF_DOCKER_LOG="$NF_DOCKER_LOG" bash -c '
    set --
    source "$NF_TEST_SETUP" > /dev/null
    docker() {
      printf "%s\n" "$*" >> "$NF_DOCKER_LOG"
      if [[ "$*" == *"name=falkordb"* ]]; then
        printf "unrelated-container\n"
      fi
    }
    framework_falkordb_container
  '

  [ "$status" -eq 0 ]
  [ -z "$output" ]
  grep -q -- '--filter label=com.novel-forge.component=falkordb' "$NF_DOCKER_LOG"
  ! grep -q 'name=falkordb' "$NF_DOCKER_LOG"
}

@test "upgrade reuses the existing FalkorDB data volume while rebinding" {
  run env HOME="$HOME" NF_REPO_ROOT="$NF_REPO_ROOT" NF_DOCKER_LOG="$NF_DOCKER_LOG" bash -c '
    source "$NF_REPO_ROOT/pins.env"
    source "$NF_REPO_ROOT/lib/platform.sh"
    source "$NF_REPO_ROOT/lib/version.sh"
    source "$NF_REPO_ROOT/lib/migrations.sh"
    docker() {
      printf "%s\n" "$*" >> "$NF_DOCKER_LOG"
      case "$*" in
        "ps -aq --filter label="*) ;;
        "ps -aq --filter name=^/falkordb$") printf "legacy-id\n" ;;
        *HostIp*) printf "0.0.0.0\n" ;;
        inspect*com.novel-forge.component*) printf "<no value>\n" ;;
        *".Type"*) printf "volume\n" ;;
        *Mounts*".Name"*) printf "legacy-data-volume\n" ;;
        *".Source"*) printf "/var/lib/docker/volumes/legacy-data-volume/_data\n" ;;
        "inspect --format {{.Name}} legacy-id") printf "/falkordb\n" ;;
        "run -d "*) printf "new-id\n" ;;
        "ps --filter id=new-id --format {{.ID}}") printf "new-id\n" ;;
      esac
    }
    if ! migrate_0_5_0_rebind_falkordb; then
      while IFS= read -r call; do printf "docker: %s\n" "$call"; done < "$NF_DOCKER_LOG"
      exit 1
    fi
  '

  [ "$status" -eq 0 ] || {
    printf '%s\n' "$output" >&3
    false
  }
  [[ "$output" == *"Remote access is no longer possible"* ]]
  grep -q -- '--mount source=legacy-data-volume,target=/var/lib/falkordb/data' "$NF_DOCKER_LOG"
  grep -q -- '-p 127.0.0.1:6379:6379' "$NF_DOCKER_LOG"
  grep -q -- '--label com.novel-forge.component=falkordb' "$NF_DOCKER_LOG"
  grep -q -- "${NF_FALKORDB_IMAGE}" "$NF_DOCKER_LOG"
  grep -q 'rm falkordb-pre-0-5-0' "$NF_DOCKER_LOG"
}

@test "upgrade copies legacy container data into a persistent volume before replacement" {
  run env HOME="$HOME" NF_REPO_ROOT="$NF_REPO_ROOT" NF_DOCKER_LOG="$NF_DOCKER_LOG" bash -c '
    source "$NF_REPO_ROOT/pins.env"
    source "$NF_REPO_ROOT/lib/platform.sh"
    source "$NF_REPO_ROOT/lib/version.sh"
    source "$NF_REPO_ROOT/lib/migrations.sh"
    docker() {
      printf "%s\n" "$*" >> "$NF_DOCKER_LOG"
      case "$*" in
        "ps -aq --filter label="*) ;;
        "ps -aq --filter name=^/falkordb$") printf "legacy-id\n" ;;
        *HostIp*) printf "0.0.0.0\n" ;;
        inspect*com.novel-forge.component*) printf "<no value>\n" ;;
        "inspect --format {{.Name}} legacy-id") printf "/falkordb\n" ;;
        "run -d "*) printf "new-id\n" ;;
        "ps --filter id=new-id --format {{.ID}}") printf "new-id\n" ;;
      esac
    }
    migrate_0_5_0_rebind_falkordb
  '

  [ "$status" -eq 0 ]
  grep -q 'cp legacy-id:/var/lib/falkordb/data/.' "$NF_DOCKER_LOG"
  grep -q 'volume create novel-forge-falkordb-data' "$NF_DOCKER_LOG"
  grep -q 'create --name novel-forge-falkordb-seed-' "$NF_DOCKER_LOG"
  grep -q 'cp .*novel-forge-falkordb-seed-.*:/var/lib/falkordb/data' "$NF_DOCKER_LOG"
  grep -q -- '--mount source=novel-forge-falkordb-data,target=/var/lib/falkordb/data' "$NF_DOCKER_LOG"
}
