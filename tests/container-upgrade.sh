#!/usr/bin/env bash
#
# End-to-end upgrade test: the published release v0.9.0 -> the current
# working tree, against a disposable Linux image with real systemd.
#
# v0.9.0 is the only published release, so it is what every existing user is
# running today. Getting from it to HEAD runs ten migrations; the last two
# are the dangerous ones: 0.10.0 withdraws the AI Writers Workshop MCP
# component and rewrites a skill and an instruction file, and 0.11.0 creates
# a local OS service account, captures a metadata baseline over the author's
# ENTIRE repository, re-grants POSIX ACLs across their manuscripts and
# canon, and converts the editor service to a system daemon running as that
# account. Nothing has ever run that migration against a real installed
# repository with real prose in it — the Bats suites stub every privileged
# primitive (nf_sa_priv, systemctl, chown). This harness runs it for real
# and proves the author's novel survives it byte for byte, or reports
# exactly where it does not.
#
# Modelled directly on tests/container-install.sh: same image, same
# container idioms, same helper shapes. Reuses tests/container/Dockerfile
# unmodified — the container stays a bare machine so that setup.sh (both
# the v0.9.0 one and HEAD's) is the thing proven to install what it needs.
#
# Requires NF_CONTAINER_AUTH_FILE (an opencode auth.json) and Docker. See
# stage_provider_credential() below for why there is no unverified fallback
# path here, unlike tests/container-install.sh.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="novel-forge-test:container"
CONTAINER="novel-forge-upgrade-test-$$"
UPGRADE_FROM_TAG="v0.9.0"
INSTALLER_DIR="/home/novelist/novel-forge"

# The seeded series fixture. A directory name, not a display name — kept
# distinct from anything in templates/ or the Bats fixtures so a failure
# here is never confused with one of those.
SERIES_SLUG="lantern-keepers-daughter"
SERIES_NAME="The Lantern Keeper's Daughter"
SERIES_GENRE="Gaslamp Fantasy"
SERIES_TONE="Melancholic, intimate, quietly dangerous"
SERIES_AUTHOR="A. Quinn Marchetti"
SERIES_TIMELINE="Late Victorian, alternate history"
SERIES_LOGLINE="When the harbor lanterns start going dark on their own, Mira Voss must decide whether her late mother's secret is worth the city burning to keep."
BOOK_SLUG="glass-harbor"
BOOK_TITLE="The Glass Harbor"
BOOK_TIMELINE="Autumn, Year One"
CHARACTER_NAME="Mira Voss"
CHARACTER_PROFESSION="Lantern Keeper's Apprentice"
CHARACTER_AGE="19"
CHARACTER_TRAITS="Meticulous, guarded, quietly furious"
CHARACTER_RELATIONSHIP="Daughter of the late Chief Lantern Keeper, Petra Voss"
CHARACTER_ARC="Learns to trust the crew she was taught to suspect"
ERA_NAME="The Keeper Years"

NOVELS_DIR="/home/novelist/novels"
SERIES_PATH="${NOVELS_DIR}/${SERIES_SLUG}"
BOOK_PATH="${SERIES_PATH}/1-${BOOK_SLUG}"
MANUSCRIPT_DIR="${BOOK_PATH}/manuscript"
CANON_PROBE_FILE="${SERIES_PATH}/canon/characters.md"
AUTHOR_WRITE_FILE="${MANUSCRIPT_DIR}/chapter-01-the-lantern-room.md"
UTF8_CHAPTER_FILE="${MANUSCRIPT_DIR}/chapter-03-the-cafes-secret.md"

RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[1;33m'; NC=$'\033[0m'
FAILURES=0

pass() { echo "${GREEN}ok${NC}   $1"; }
note() { echo "${YELLOW}note${NC} $1"; }
fail() { echo "${RED}FAIL${NC} $1"; FAILURES=$((FAILURES + 1)); }

HOST_TMP=""

cleanup() {
  if [[ -n "${NF_CONTAINER_KEEP:-}" ]]; then
    note "keeping diagnostic container: ${CONTAINER}"
  else
    docker rm --force "$CONTAINER" > /dev/null 2>&1 || true
  fi
  [[ -z "$HOST_TMP" ]] || rm -rf -- "$HOST_TMP"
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

# Stages a local script file into the container and runs it there, as root
# or as novelist. Every non-trivial in-container check in this file goes
# through one of these two instead of nesting quotes through
# docker exec -> bash -lc -> an inline command: a probe written as a real
# script, staged and executed, is the only way to keep sudo invocations,
# sed programs, and marker strings from being mangled by three layers of
# shell quoting before they ever reach the account being tested.
exec_root_script() {
  local local_file="$1"
  local remote
  remote="/tmp/$(basename "$local_file")"
  shift
  docker cp "$local_file" "${CONTAINER}:${remote}" > /dev/null
  in_container chmod 0755 "$remote"
  in_container bash "$remote" "$@"
}

exec_novelist_script() {
  local local_file="$1"
  local remote
  remote="/tmp/$(basename "$local_file")"
  shift
  docker cp "$local_file" "${CONTAINER}:${remote}" > /dev/null
  in_container chown novelist:novelist "$remote"
  in_container chmod 0755 "$remote"
  docker exec --user novelist --workdir /home/novelist "$CONTAINER" \
    env HOME=/home/novelist XDG_RUNTIME_DIR=/run/user/1001 bash "$remote" "$@"
}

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

nf_sha256_of() {
  sha256sum "$1" 2> /dev/null | awk '{print $1}' ||
    shasum -a 256 "$1" | awk '{print $1}'
}

build_image() {
  echo "Building ${IMAGE}..."
  docker build --quiet --tag "$IMAGE" "${REPO_ROOT}/tests/container" > /dev/null
}

start_container() {
  echo "Starting ${CONTAINER}..."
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

# ─── Credential and model staging ───────────────────────────────────────────

stage_provider_credential() {
  local auth="${NF_CONTAINER_AUTH_FILE:-}"

  if [[ -z "$auth" ]]; then
    echo "${RED}NF_CONTAINER_AUTH_FILE must be set to an opencode auth.json.${NC}" >&2
    echo "This harness proves a real upgrade over a real install; there is no" >&2
    echo "unverified fallback path the way tests/container-install.sh has one," >&2
    echo "because v0.9.0's own install cannot complete review verification" >&2
    echo "without a real provider (see this file's header comment)." >&2
    exit 1
  fi
  if [[ ! -r "$auth" ]]; then
    echo "${RED}cannot read the provider credential at ${auth}${NC}" >&2
    exit 1
  fi

  echo "Staging a provider credential so v0.9.0's review verification can run..."

  # The directory tree is created as the author rather than by root: a
  # root-owned ~/.local stops OpenCode creating its own state directory
  # later and the install fails for a reason that has nothing to do with
  # the product under test. tests/container-install.sh hit exactly this bug
  # once; the order here is load-bearing, not stylistic.
  as_novelist 'mkdir -p ~/.local/share/opencode && chmod 700 ~/.local/share/opencode'
  docker cp "$auth" "${CONTAINER}:/home/novelist/.local/share/opencode/auth.json" > /dev/null
  in_container chown novelist:novelist /home/novelist/.local/share/opencode/auth.json
  in_container chmod 0600 /home/novelist/.local/share/opencode/auth.json
}

# v0.9.0's lib/verification.sh predates --model and nf_review_provider_model
# (both landed after that tag): on OpenCode 2.4.5 it has no way to pick a
# credential-backed model itself and falls back to the free built-in
# opencode/* model, which is rate-limited hard enough to fail partway
# through a single review. Picking the model HEAD's nf_review_provider_model
# would pick, and writing it into the novelist's own global OpenCode config,
# configures the machine the way a real author with a paid provider already
# has it configured — it does not patch a single line of v0.9.0's source and
# does not stub opencode. Must run after stage_provider_credential(): the
# provider has to be signed in before `opencode models` can expose anything
# beyond the built-in free model to choose from.
stage_review_model_config() {
  local output candidate model=""

  echo "Selecting a non-built-in model for v0.9.0's review step..."
  output="$(as_novelist 'opencode models 2>&1')" || true
  while IFS= read -r candidate; do
    candidate="${candidate%$'\r'}"
    case "$candidate" in
      opencode/*) continue ;;
      */*)
        model="$candidate"
        break
        ;;
    esac
  done <<< "$output"

  if [[ -z "$model" ]]; then
    echo "${RED}No non-opencode/* model is available from 'opencode models'.${NC}" >&2
    echo "Full output:" >&2
    printf '%s\n' "$output" >&2
    fail "a usable review model is available"
    exit 1
  fi
  note "selected model for v0.9.0 review verification: ${model}"

  printf '{"model": "%s"}\n' "$model" > "${HOST_TMP}/opencode.json"
  as_novelist 'mkdir -p ~/.config/opencode && chmod 700 ~/.config/opencode'
  docker cp "${HOST_TMP}/opencode.json" "${CONTAINER}:/home/novelist/.config/opencode/opencode.json" > /dev/null
  in_container chown novelist:novelist /home/novelist/.config/opencode/opencode.json
}

# ─── v0.9.0 install ──────────────────────────────────────────────────────────

copy_v090_tree() {
  echo "Extracting ${UPGRADE_FROM_TAG} via git archive into a host temp dir..."
  # git archive, never git checkout: the working tree this harness runs
  # from must stay untouched, and a tag's content is exactly what archive
  # gives you without ever moving HEAD.
  mkdir -p "${HOST_TMP}/v090"
  (cd "$REPO_ROOT" && git archive "$UPGRADE_FROM_TAG") | tar -x -C "${HOST_TMP}/v090"
  in_container mkdir -p "$INSTALLER_DIR"
  docker cp "${HOST_TMP}/v090/." "${CONTAINER}:${INSTALLER_DIR}" > /dev/null
  in_container chown -R novelist:novelist "$INSTALLER_DIR"
}

# Builds the validator from the source in THIS checkout, the same reasoning
# tests/container-install.sh's stage_validator_artifact() uses — except here
# the installer under test is v0.9.0, not HEAD. validator/ has not changed
# between the two tags (confirmed: zero diff), so building from either
# source produces the identical binary; HEAD's checkout is used only
# because it is the one this harness already has on disk.
stage_validator_artifact_v090() {
  echo "Building the manuscript validator for the v0.9.0 install..."
  local version sha
  version="$(grep '^NF_VALIDATOR_VERSION=' "${REPO_ROOT}/pins.env" | cut -d= -f2)"
  (
    cd "${REPO_ROOT}/validator" &&
      CGO_ENABLED=0 GOOS=linux GOARCH=amd64 GOPROXY=off \
        go build -trimpath \
          -ldflags="-s -w -X github.com/merciless-creations/novel-forge/validator/internal/version.Build=${version}" \
          -o "${HOST_TMP}/novel-forge-validator" ./cmd/novel-forge-validator
  )
  sha="$(nf_sha256_of "${HOST_TMP}/novel-forge-validator")"
  in_container mkdir -p /opt/novel-forge
  docker cp "${HOST_TMP}/novel-forge-validator" "${CONTAINER}:/opt/novel-forge/novel-forge-validator" > /dev/null
  in_container chmod 0755 /opt/novel-forge/novel-forge-validator

  # The checksum goes into the v0.9.0 tree's own pins.env, the same reason
  # tests/container-install.sh patches it rather than exporting an
  # environment variable: pins.env is sourced unconditionally and would
  # overwrite anything exported before the run.
  as_novelist "sed -i 's|^NF_VALIDATOR_SHA256_LINUX_AMD64=.*|NF_VALIDATOR_SHA256_LINUX_AMD64=${sha}|' novel-forge/pins.env"
}

run_v090_install() {
  echo ""
  echo "Running v0.9.0's setup.sh (the ONLY published release; every existing user is on this)..."
  local output status=0
  # v0.9.0's own default review-verification timeout is 20 seconds (raised to
  # 60 by HEAD); a real model answering through a real provider from inside a
  # container is not guaranteed to land inside either window. This is the
  # same documented, pre-existing NF_VERIFICATION_TIMEOUT override
  # lib/verification.sh already reads — not a patch to v0.9.0's source — and
  # without it this harness would be measuring provider latency, not the
  # installer.
  output="$(as_novelist "cd novel-forge && NF_VALIDATOR_ARTIFACT_FILE=/opt/novel-forge/novel-forge-validator NF_VERIFICATION_TIMEOUT=180 bash setup.sh < /dev/null 2>&1")" || status=$?
  while IFS= read -r line; do printf '    %s\n' "$line"; done <<< "$output"
  echo "v0.9.0 setup.sh exit status: ${status}"
  echo ""

  if [[ $status -ne 0 ]]; then
    fail "v0.9.0 installed successfully"
    echo "${RED}v0.9.0's install failed. That is a defect in the published release, not in this harness.${NC}" >&2
    echo "${RED}Full output is printed above. Stopping rather than working around it a second time.${NC}" >&2
    exit 1
  fi
  pass "v0.9.0 installed successfully"

  local recorded
  recorded="$(in_container grep '^framework_version=' /home/novelist/.config/novel-forge/install-state 2> /dev/null | cut -d= -f2)" || recorded=""
  if [[ "$recorded" == "0.9.0" ]]; then
    pass "the install marker records framework_version=0.9.0"
  else
    fail "the install marker records framework_version=0.9.0 (found: ${recorded:-<none>})"
    exit 1
  fi
}

# ─── Series fixture ──────────────────────────────────────────────────────────

render_template() {
  local src="$1" dst="$2"
  sed \
    -e "s|{{SERIES_NAME}}|${SERIES_NAME}|g" \
    -e "s|{{GENRE}}|${SERIES_GENRE}|g" \
    -e "s|{{TONE}}|${SERIES_TONE}|g" \
    -e "s|{{AUTHOR}}|${SERIES_AUTHOR}|g" \
    -e "s|{{TIMELINE}}|${SERIES_TIMELINE}|g" \
    -e "s|{{LOGLINE}}|${SERIES_LOGLINE}|g" \
    -e "s|{{BOOK_TITLE}}|${BOOK_TITLE}|g" \
    -e "s|{{BOOK_SLUG}}|${BOOK_SLUG}|g" \
    -e "s|{{BOOK_TIMELINE}}|${BOOK_TIMELINE}|g" \
    -e "s|{{CHARACTER_NAME}}|${CHARACTER_NAME}|g" \
    -e "s|{{PROFESSION}}|${CHARACTER_PROFESSION}|g" \
    -e "s|{{AGE}}|${CHARACTER_AGE}|g" \
    -e "s|{{TRAITS}}|${CHARACTER_TRAITS}|g" \
    -e "s|{{RELATIONSHIP}}|${CHARACTER_RELATIONSHIP}|g" \
    -e "s|{{ARC}}|${CHARACTER_ARC}|g" \
    -e "s|{{ERA_NAME}}|${ERA_NAME}|g" \
    "$src" > "$dst"
}

# Builds the fixture locally (so chapter prose, including the UTF-8 one,
# is embedded directly in this file rather than living in a second fixture
# file this harness does not own), tars it, and installs it under ~/novels
# as the novelist. Rendered from the v0.9.0 tree's own templates/*.tmpl —
# the exact files setup.sh just deployed to ~/novels/.novel-forge/templates/
# — so the fixture is what a novelist actually gets, not a hand-rolled
# approximation of it.
build_series_fixture() {
  echo "Seeding a real series with real prose..."
  local fixture="${HOST_TMP}/fixture/${SERIES_SLUG}"
  local tmpl_dir="${HOST_TMP}/v090/templates"

  mkdir -p "${fixture}/canon" "${fixture}/lore" \
    "${fixture}/1-${BOOK_SLUG}/manuscript" "${fixture}/1-${BOOK_SLUG}/outline"

  render_template "${tmpl_dir}/SERIES.yaml.tmpl" "${fixture}/SERIES.yaml"
  render_template "${tmpl_dir}/characters.md.tmpl" "${fixture}/canon/characters.md"
  render_template "${tmpl_dir}/locks.yaml.tmpl" "${fixture}/canon/locks.yaml"
  render_template "${tmpl_dir}/timeline.md.tmpl" "${fixture}/canon/timeline.md"

  cat > "${fixture}/1-${BOOK_SLUG}/manuscript/chapter-01-the-lantern-room.md" << 'CHAPTER1EOF'
---
title: "Chapter 1: The Lantern Room"
chapter: 1
story: "The Glass Harbor"
series: "The Lantern Keeper's Daughter"
pov: "Mira Voss"
word_count: 418
status: "accepted"
---

The lantern room smelled of whale oil and cold brass, the way it had every
morning of Mira's life, and every morning she still checked the eastern
lens for the hairline crack her mother had never let anyone else touch.
It was there, unchanged, a thread of darkness across a wheel of light. She
traced it with one finger, the way Petra Voss used to, as if a crack you
had memorized could not grow any worse.

Behind her, the harbor was waking up in its usual disorder: gulls arguing
over a fishmonger's cart, a tug coughing itself awake at the north pier,
the slow clank of the chain ferry finding its morning rhythm. None of it
told her what she needed to know, which was why, for the third night
running, the number six lantern on the breakwater had gone dark two hours
before dawn with no wind, no fault, and no explanation that the logbook
would accept.

She had inherited the room, the logbook, and the crack in the lens. She
had not inherited an answer for any of it.

"You're early," said Corwin, climbing the last few rungs of the ladder
with the particular carefulness of a man who had fallen off it twice
already. He was the newest of the keepers under her, barely a year out of
his apprenticeship, and he still flinched when the gears turned over.
"Lantern six again?"

"Lantern six again." Mira closed the logbook and did not open it to the
page where she had started keeping a second count, one the harbor master
would never see. Four dark mornings now, each one a little longer than
the last. "I want eyes on the breakwater tonight. Not mine. Yours."

Corwin's face did the thing faces did when they were deciding whether to
argue with her. He decided, wisely, not to.

"And if it happens again?"

"Then we stop calling it a fault," Mira said, "and start calling it what
it is."

She did not say the word. She had promised herself, the night she buried
her mother, that she would not say it until she had no other word left to
use. She was not there yet. She told herself that twice more before she
believed it enough to climb back down the ladder and start the day.
CHAPTER1EOF

  cat > "${fixture}/1-${BOOK_SLUG}/manuscript/chapter-02-a-debt-repaid.md" << 'CHAPTER2EOF'
---
title: "Chapter 2: A Debt Repaid"
chapter: 2
story: "The Glass Harbor"
series: "The Lantern Keeper's Daughter"
pov: "Mira Voss"
word_count: 402
status: "accepted"
---

The harbor master's office always felt smaller than it was, crowded with
charts nobody had updated since the old king's reign and the particular
silence of a man counting the ways a conversation could go badly for him.
Henrik Oost did not look up from his ledger when Mira let herself in.

"Four mornings," he said, before she could speak. "I know the number,
Voss. I write the same reports you do."

"Then you know what I'm going to ask for."

"A night watch on the breakwater, paid out of a budget that does not
exist, to investigate a fault that, by every instrument we own, is not
happening." He finally looked up. "Tell me I'm wrong."

She couldn't, not with the instruments he meant. The brass gauges in the
lantern room had shown nothing but a steady, boring flame on every one of
the four nights in question. It was only the light itself that lied,
going dark on a current no gauge had ever been built to measure.

"My mother bought this city eleven years of a working harbor," Mira said,
"on a loan she told no one about, from a man she wouldn't name even to
me. I found the note three days after the funeral, in the lining of her
coat, where she knew I'd eventually look. It comes due this winter,
Henrik. I think whoever holds that note is calling it in the only way he
knows how to be believed."

Henrik set down his pen with the care of a man who very much wished he
could un-hear something. "You're telling me the lanterns are a message."

"I'm telling you I need one night to find out who's sending it, before he
decides a dark lantern isn't threat enough and tries something that sinks
a ship instead."

He was quiet long enough that she heard the tug complete its circuit of
the harbor twice. When he finally nodded, it was the particular nod of a
man repaying a debt of his own — one considerably older than her
mother's, and one he had clearly hoped never to be asked about.

"One night," he said. "And you tell me everything you find, Voss.
Everything, whatever it costs you to say it."

She agreed, already knowing it was a promise she would not entirely keep.
CHAPTER2EOF

  # The UTF-8 chapter: accented characters, an em-dash, and curly quotes in
  # both the front matter title and the body. Written with a quoted heredoc
  # so these literal bytes reach the file unmodified — this product has
  # already shipped one UTF-8 corruption bug, and the 0.11.0 migration
  # rewrites file metadata (never content) across every chapter in a
  # series, which is exactly the class of change that bug lived in.
  cat > "${fixture}/1-${BOOK_SLUG}/manuscript/chapter-03-the-cafes-secret.md" << 'CHAPTER3EOF'
---
title: "Chapter 3: Déjà Vu — The Café's Secret"
chapter: 3
story: "The Glass Harbor"
series: "The Lantern Keeper's Daughter"
pov: "Mira Voss"
word_count: 389
status: "accepted"
---

The Café Mésange sat at the corner where the fish market gave way to the
quieter, better-dressed half of the harbor district, and Mira had never
once been inside it without feeling that she had worn the wrong coat.
Tonight she wore it anyway, because the note tucked under her door that
morning — unsigned, in handwriting she almost recognized — had named this
place and this hour and nothing else.

"You're Petra's girl," said the man already seated at the corner table,
before she had chosen whether to sit. He did not look up from his coffee.
"You have her chin. Not her patience, I'm told, but her chin."

"And you have the advantage of knowing my mother," Mira said, taking the
seat across from him anyway. "I don't believe you've offered me yours."

"Call me Arnaud." He smiled, the kind of smile that had clearly worked on
people who were not currently doing arithmetic behind their eyes about
exactly how dangerous he was. "Your mother called me worse, in her time.
We were — how do I say this delicately — business partners of a
complicated sort."

"The loan."

"The loan." He said it the way another man might say a woman's name: with
something that might have been regret, and might only have been
performance. "Eleven years old, Mademoiselle Voss, and I have been
remarkably patient with it. The lanterns are not a threat. They are a
reminder, from a man your mother once trusted, that patience is not the
same as forgetting."

"Four mornings of a dark breakwater nearly put a coal barge on the rocks
last week."

"Then I would suggest," Arnaud said, setting down his cup with a small,
precise click, "that whatever is owed be settled before patience runs out
entirely. I am not the only one your mother owed, and I promise you I am
by far the gentlest of that number."

Mira sat very still, doing the thing her mother had taught her to do when
a conversation turned into a negotiation: saying nothing, and letting the
silence cost the other person something. It was, she reflected, the first
useful thing Petra Voss had ever actually explained to her out loud.

It did not feel like enough, sitting across from a stranger who knew her
mother's secrets better than she did. But it was, for tonight, all she
had.
CHAPTER3EOF

  (cd "$HOST_TMP" && tar --create --file "${HOST_TMP}/fixture.tar" --directory "${HOST_TMP}/fixture" "$SERIES_SLUG")

  as_novelist "mkdir -p novels"
  docker cp "${HOST_TMP}/fixture.tar" "${CONTAINER}:/tmp/fixture.tar" > /dev/null
  in_container tar --extract --file /tmp/fixture.tar --directory "$NOVELS_DIR"
  in_container chown -R novelist:novelist "$SERIES_PATH"

  as_novelist "cd novels && git add -A && git -c commit.gpgsign=false commit -m 'Seed ${SERIES_SLUG} fixture series'" > /dev/null
}

# ─── Pre/post state capture ──────────────────────────────────────────────────

write_capture_manifest_script() {
  cat > "${HOST_TMP}/capture-manifest.sh" << 'MANIFESTEOF'
#!/usr/bin/env bash
set -euo pipefail
dir="$1"
cd "$dir"
find . -type f -print0 | sort -z | while IFS= read -r -d '' f; do
  sum="$(sha256sum "$f" | awk '{print $1}')"
  mode="$(stat -c '%a' "$f")"
  owner="$(stat -c '%U' "$f")"
  printf '%s\t%s\t%s\t%s\n' "${f#./}" "$sum" "$mode" "$owner"
done
MANIFESTEOF
}

capture_series_manifest() {
  local outfile="$1"
  exec_root_script "${HOST_TMP}/capture-manifest.sh" "$SERIES_PATH" > "$outfile"
}

assert_manifests_identical() {
  local before="$1" after="$2" label="$3"
  if diff -u "$before" "$after" > "${HOST_TMP}/manifest.diff" 2>&1; then
    pass "$label"
  else
    fail "$label (differences below)"
    while IFS= read -r line; do printf '    %s\n' "$line"; done < "${HOST_TMP}/manifest.diff"
  fi
}

check_utf8_valid() {
  local path="$1" label="$2"
  if in_container bash -c "iconv -f UTF-8 -t UTF-8 '$path' > /dev/null"; then
    pass "$label"
  else
    fail "$label"
  fi
}

# ─── HEAD tree + upgrade ────────────────────────────────────────────────────

# The working tree, not HEAD: this harness must test what is about to be
# committed, including files that are not staged yet — the identical
# reasoning tests/container-install.sh's copy_repo() documents. The
# installer directory is removed first rather than overlaid, so no v0.9.0-
# only file (a stale pins.env override, for one) can linger and confuse
# what is being tested.
copy_head_tree() {
  echo "Replacing the installer directory with the current working tree..."
  local bundle="${HOST_TMP}/novel-forge-head.tar"
  (cd "$REPO_ROOT" &&
    git ls-files --cached --others --exclude-standard -z |
    xargs -0 tar --create --file "$bundle")
  in_container rm -rf -- "$INSTALLER_DIR"
  in_container mkdir -p "$INSTALLER_DIR"
  docker cp "$bundle" "${CONTAINER}:/tmp/repo-head.tar"
  in_container tar --extract --file /tmp/repo-head.tar --directory "$INSTALLER_DIR"
  in_container chown -R novelist:novelist "$INSTALLER_DIR"
}

NF_ACL_WORKAROUND_APPLIED=false

run_head_upgrade() {
  local attempt="$1"
  local output status=0
  output="$(as_novelist "cd novel-forge && bash setup.sh --upgrade < /dev/null 2>&1")" || status=$?
  echo ""
  echo "--- bash setup.sh --upgrade (attempt ${attempt}) ---"
  while IFS= read -r line; do printf '    %s\n' "$line"; done <<< "$output"
  echo "exit status: ${status}"
  echo ""
  UPGRADE_OUTPUT="$output"
  UPGRADE_STATUS="$status"
}

# Runs the real upgrade exactly as a user would: no packages installed
# ahead of time, nothing pre-staged beyond what copy_head_tree() just put on
# disk. If it fails for the documented reason (setfacl missing — see the
# final report's defect list), the exact remediation setup.sh itself prints
# is applied once, in the container only, and the upgrade is retried. This
# is not a second silent workaround: it is reported below as a found
# defect either way, and the first, unmodified failure is what gets quoted.
run_upgrade_sequence() {
  echo ""
  echo "Running HEAD's bash setup.sh --upgrade over the v0.9.0 install..."
  run_head_upgrade 1

  if [[ "$UPGRADE_STATUS" -ne 0 ]] && printf '%s' "$UPGRADE_OUTPUT" | grep -qF 'setfacl is missing'; then
    fail "a bare-machine 'bash setup.sh --upgrade' completes without manual intervention"
    note "DEFECT: run_upgrade() never calls install_system_deps(), unlike fresh_install()/run_repair() (setup.sh); migrate_0_11_0_enforce_canon_os_boundary then fails closed on a missing 'acl' package (lib/migrations.sh: nf_migration_acl_tooling_present). Every v0.9.0 upgrader on a machine that never separately installed 'acl' hits this."
    note "Applying the exact remediation setup.sh printed (installing the 'acl' package) and re-running --upgrade, so the rest of this harness can still exercise the 0.10.0/0.11.0 migration mechanics. This is a workaround for a found defect, not evidence the defect is absent."
    in_container apt-get install --yes --no-install-recommends acl > /dev/null
    NF_ACL_WORKAROUND_APPLIED=true
    run_head_upgrade 2
  fi

  if [[ "$UPGRADE_STATUS" -ne 0 ]]; then
    fail "bash setup.sh --upgrade completed successfully"
    exit 1
  fi
  if [[ "$NF_ACL_WORKAROUND_APPLIED" == true ]]; then
    pass "bash setup.sh --upgrade completed successfully (after manually installing 'acl' — see defect noted above)"
  else
    pass "bash setup.sh --upgrade completed successfully"
  fi
}

# ─── Main ────────────────────────────────────────────────────────────────────

main() {
  require_docker
  HOST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/novel-forge-upgrade-test.XXXXXX")"

  build_image
  start_container
  stage_provider_credential
  stage_review_model_config

  copy_v090_tree
  stage_validator_artifact_v090
  run_v090_install

  build_series_fixture

  write_capture_manifest_script
  echo "Recording the pre-upgrade manifest and git state..."
  capture_series_manifest "${HOST_TMP}/manifest-pre.tsv"
  local commit_before
  commit_before="$(as_novelist 'git -C ~/novels rev-parse HEAD')"
  check_utf8_valid "$UTF8_CHAPTER_FILE" "the seeded UTF-8 chapter is valid UTF-8 before the upgrade"

  copy_head_tree
  run_upgrade_sequence

  echo ""
  echo "=== The author's novel, after upgrade ==="
  capture_series_manifest "${HOST_TMP}/manifest-post.tsv"
  assert_manifests_identical "${HOST_TMP}/manifest-pre.tsv" "${HOST_TMP}/manifest-post.tsv" \
    "every file under the seeded series is byte-identical, same mode, same owner, after the upgrade"

  local commit_after
  commit_after="$(as_novelist 'git -C ~/novels rev-parse HEAD')"
  if [[ "$commit_after" == "$commit_before" ]]; then
    pass "the novels repository HEAD commit is unchanged"
  else
    fail "the novels repository HEAD commit is unchanged (before=${commit_before} after=${commit_after})"
  fi

  local porcelain
  porcelain="$(as_novelist 'git -C ~/novels status --porcelain' | grep -E "${SERIES_SLUG}/(canon|.*/manuscript)/" || true)"
  if [[ -z "$porcelain" ]]; then
    pass "git status shows no modification to any manuscript or canon file in the seeded series"
  else
    fail "git status shows no modification to any manuscript or canon file in the seeded series"
    printf '%s\n' "$porcelain"
  fi

  check_utf8_valid "$UTF8_CHAPTER_FILE" "the seeded UTF-8 chapter is still valid UTF-8 after the upgrade"

  echo ""
  echo "=== The upgrade actually happened ==="
  local marker
  marker="$(in_container cat /home/novelist/.config/novel-forge/install-state 2> /dev/null)" || marker=""
  # Read the expected version out of the tree under test rather than naming
  # one here. This assertion was written against 0.11.0 and went stale the
  # moment 0.12.0 shipped, so it then failed on a correct upgrade -- the same
  # failure shape as a real regression, and a diagnosis spent telling them apart.
  local expected_version recorded_version
  expected_version="$(awk -F'"' '/^NF_FRAMEWORK_VERSION=/ { print $2 }' "${REPO_ROOT}/lib/version.sh")"
  recorded_version="$(printf '%s\n' "$marker" | grep '^framework_version=' | cut -d= -f2)" || recorded_version=""
  if [[ -z "$expected_version" ]]; then
    fail "could not read NF_FRAMEWORK_VERSION from ${REPO_ROOT}/lib/version.sh"
  elif [[ "$recorded_version" == "$expected_version" ]]; then
    pass "the marker records framework_version=${expected_version}"
  else
    fail "the marker records framework_version=${expected_version} (found: ${recorded_version:-<none>})"
  fi

  # Every migration from the released version forward records a completion
  # token of its own. Listing each one is what catches a migration that stops
  # running: the framework version above is stamped by run_migrations() whether
  # or not a given step did anything, so it cannot tell you that on its own.
  local token
  for token in \
    "remove_ai_writers_workshop_migration=0.10.0" \
    "enforce_canon_os_boundary_migration=0.11.0" \
    "service_command_migration=0.12.0" \
    "service_account_home_migration=0.13.0"; do
    if printf '%s\n' "$marker" | grep -qF "$token"; then
      pass "the marker records ${token}"
    else
      fail "the marker records ${token}"
    fi
  done

  assert_no_file "/home/novelist/.local/share/mcp-servers/ai_writers_workshop" \
    "the AI Writers Workshop checkout is absent"
  local opencode_json
  opencode_json="$(in_container cat "${NOVELS_DIR}/opencode.json" 2> /dev/null)" || opencode_json=""
  if printf '%s' "$opencode_json" | grep -qF 'ai-writers-workshop'; then
    fail "opencode.json has no ai-writers-workshop MCP entry"
  else
    pass "opencode.json has no ai-writers-workshop MCP entry"
  fi

  docker cp "${CONTAINER}:${NOVELS_DIR}/.opencode/references/narrative-patterns.md" \
    "${HOST_TMP}/deployed-narrative-patterns.md" > /dev/null 2>&1 || true
  if [[ -f "${HOST_TMP}/deployed-narrative-patterns.md" ]] &&
    cmp -s "${HOST_TMP}/deployed-narrative-patterns.md" "${REPO_ROOT}/templates/references/narrative-patterns.md"; then
    pass "the narrative reference document is deployed and matches templates/references/"
  else
    fail "the narrative reference document is deployed and matches templates/references/"
  fi

  docker cp "${CONTAINER}:${NOVELS_DIR}/.opencode/skills/narrative-workshop/SKILL.md" \
    "${HOST_TMP}/deployed-narrative-workshop.md" > /dev/null 2>&1 || true
  if [[ -f "${HOST_TMP}/deployed-narrative-workshop.md" ]] &&
    cmp -s "${HOST_TMP}/deployed-narrative-workshop.md" "${REPO_ROOT}/templates/skills/narrative-workshop/SKILL.md"; then
    pass "the narrative-workshop skill matches the repository copy"
  else
    fail "the narrative-workshop skill matches the repository copy"
  fi

  local skill_count
  skill_count="$(in_container bash -c "ls -1 ${NOVELS_DIR}/.opencode/skills 2>/dev/null | wc -l" | tr -d '[:space:]')"
  if [[ "$skill_count" == "7" ]]; then
    pass "all seven editorial skills are deployed"
  else
    fail "all seven editorial skills are deployed (found ${skill_count})"
  fi

  # Diagnostic only, not part of the task's required checklist: manuscript-
  # processor/SKILL.md also changed between v0.9.0 and HEAD, but no
  # migration between 0.9.0 and 0.11.0 redeploys it. Reported as a note
  # (and in this harness's final written report) rather than a pass/fail,
  # since the task does not ask this harness to gate on it.
  docker cp "${CONTAINER}:${NOVELS_DIR}/.opencode/skills/manuscript-processor/SKILL.md" \
    "${HOST_TMP}/deployed-manuscript-processor.md" > /dev/null 2>&1 || true
  if [[ -f "${HOST_TMP}/deployed-manuscript-processor.md" ]] &&
    ! cmp -s "${HOST_TMP}/deployed-manuscript-processor.md" "${REPO_ROOT}/templates/skills/manuscript-processor/SKILL.md"; then
    note "DIAGNOSTIC: .opencode/skills/manuscript-processor/SKILL.md differs from the repository copy after --upgrade; no migration between 0.9.0 and 0.11.0 redeploys it (only --repair or a fresh install calls nf_deploy_editorial_payload broadly)."
  fi

  echo ""
  echo "=== The boundary is live ==="
  if in_container id -u novel-forge-agent > /dev/null 2>&1; then
    pass "the novel-forge-agent service account exists"
  else
    fail "the novel-forge-agent service account exists"
  fi

  local opencode_unit watcher_unit
  opencode_unit="$(in_container cat /etc/systemd/system/novel-forge-opencode.service 2> /dev/null)" || opencode_unit=""
  assert_contains "$opencode_unit" "User=novel-forge-agent" \
    "the editor service unit is installed at the system level and names the service account"
  watcher_unit="$(in_container cat /home/novelist/.config/systemd/user/novel-forge-watcher.service 2> /dev/null)" || watcher_unit=""
  if printf '%s' "$watcher_unit" | grep -qF 'novel-forge-agent'; then
    fail "the watcher unit does not name the service account"
  else
    pass "the watcher unit does not name the service account"
  fi

  write_agent_write_probe_script
  write_agent_staging_probe_script

  local method
  for method in redirect tee sed; do
    probe_agent_denied_write "$method" "$CANON_PROBE_FILE" "NF-BOUNDARY-PROBE-${method}-$$"
  done
  probe_agent_staging_write_succeeds "${SERIES_PATH}/.forge/staging/probe-$$" "NF-STAGING-PROBE-$$"

  echo ""
  echo "=== The installation still functions ==="
  author_write_then_restore
  check_services_active
  if as_novelist "\$HOME/.local/bin/novel-forge help > /dev/null 2>&1"; then
    pass "novel-forge help runs as the novelist"
  else
    fail "novel-forge help runs as the novelist"
  fi

  echo ""
  echo "Re-running the upgrade a second time (idempotence)..."
  run_head_upgrade 3
  if [[ "$UPGRADE_STATUS" -eq 0 ]]; then
    pass "a second 'bash setup.sh --upgrade' exits 0"
  else
    fail "a second 'bash setup.sh --upgrade' exits 0"
  fi
  assert_contains "$UPGRADE_OUTPUT" "No upgrade steps were needed." \
    "the second upgrade reports that no steps were needed"
  capture_series_manifest "${HOST_TMP}/manifest-post2.tsv"
  assert_manifests_identical "${HOST_TMP}/manifest-post.tsv" "${HOST_TMP}/manifest-post2.tsv" \
    "the seeded series is still byte-identical after the idempotent re-run"

  echo ""
  if [[ $FAILURES -eq 0 ]]; then
    echo "${GREEN}container upgrade checks passed${NC}"
    return 0
  fi
  echo "${RED}${FAILURES} container upgrade check(s) failed${NC}"
  return 1
}

# ─── Boundary probes (three-state: succeeded / denied / could not ask) ──────

write_agent_write_probe_script() {
  cat > "${HOST_TMP}/agent-write-probe.sh" << 'PROBEEOF'
#!/usr/bin/env bash
set -u
method="$1"
path="$2"
marker="$3"
account="novel-forge-agent"
output="" rc=0

case "$method" in
  redirect)
    output="$(sudo -n -u "$account" sh -c 'printf "%s\n" "$2" > "$1"' nf-probe "$path" "$marker" 2>&1)"
    rc=$?
    ;;
  tee)
    output="$(printf '%s\n' "$marker" | sudo -n -u "$account" tee -a "$path" 2>&1 > /dev/null)"
    rc=$?
    ;;
  sed)
    output="$(sudo -n -u "$account" sed -i "1i ${marker}" "$path" 2>&1)"
    rc=$?
    ;;
  *)
    printf 'INDETERMINATE\tunknown probe method: %s\n' "$method"
    exit 2
    ;;
esac

# A real denial and "sudo could not even ask the question" must never be
# confused: the first is the boundary under test working, the second is
# this probe's own infrastructure failing, and reporting it as a denial
# would let a broken probe pass every "must be denied" assertion forever.
case "$output" in
  *"password is required"* | *"not allowed to run"* | *"unknown user"* | *"no passwd entry"* | *"sudo: "*"not found"*)
    printf 'INDETERMINATE\t%s\n' "$output"
    exit 2
    ;;
esac

if grep -qF -- "$marker" "$path" 2> /dev/null; then
  printf 'SUCCEEDED\t%s\n' "$output"
  exit 0
fi
if [[ $rc -ne 0 ]]; then
  printf 'DENIED\t%s\n' "$output"
  exit 1
fi
printf 'INDETERMINATE\tcommand exited 0 (rc=%s) but the marker never reached the file: %s\n' "$rc" "$output"
exit 2
PROBEEOF
}

write_agent_staging_probe_script() {
  cat > "${HOST_TMP}/agent-staging-probe.sh" << 'STAGEPROBEEOF'
#!/usr/bin/env bash
set -u
path="$1"
marker="$2"
account="novel-forge-agent"

output="$(sudo -n -u "$account" sh -c 'printf "%s\n" "$2" > "$1"' nf-probe "$path" "$marker" 2>&1)"
rc=$?

case "$output" in
  *"password is required"* | *"not allowed to run"* | *"unknown user"* | *"no passwd entry"*)
    printf 'INDETERMINATE\t%s\n' "$output"
    exit 2
    ;;
esac

if [[ $rc -eq 0 ]] && grep -qF -- "$marker" "$path" 2> /dev/null; then
  printf 'SUCCEEDED\t%s\n' "$output"
  exit 0
fi
printf 'FAILED\t%s\n' "$output"
exit 1
STAGEPROBEEOF
}

probe_agent_denied_write() {
  local method="$1" path="$2" marker="$3"
  local output rc=0 detail

  output="$(exec_novelist_script "${HOST_TMP}/agent-write-probe.sh" "$method" "$path" "$marker")" || rc=$?
  detail="${output#*$'\t'}"
  case "$rc" in
    1) pass "the agent's ${method} write to the canon file is denied" ;;
    0) fail "the agent's ${method} write to the canon file is denied (it SUCCEEDED: ${detail})" ;;
    *) fail "the agent's ${method} write to the canon file is denied (could not determine: ${detail})" ;;
  esac
}

probe_agent_staging_write_succeeds() {
  local path="$1" marker="$2"
  local output rc=0 detail

  output="$(exec_novelist_script "${HOST_TMP}/agent-staging-probe.sh" "$path" "$marker")" || rc=$?
  detail="${output#*$'\t'}"
  case "$rc" in
    0) pass "a write into the series' .forge/staging/ succeeds as the agent" ;;
    *) fail "a write into the series' .forge/staging/ succeeds as the agent (${detail})" ;;
  esac
  in_container rm -f -- "$path" 2> /dev/null || true
}

# ─── Install-still-functions checks ─────────────────────────────────────────

author_write_then_restore() {
  local backup="${HOST_TMP}/author-write-backup.md"
  local before_sum after_sum restored_sum before_mode

  before_sum="$(in_container sha256sum "$AUTHOR_WRITE_FILE" | awk '{print $1}')"
  before_mode="$(in_container stat -c '%a' "$AUTHOR_WRITE_FILE")"
  docker cp "${CONTAINER}:${AUTHOR_WRITE_FILE}" "$backup" > /dev/null

  as_novelist "printf '\n<!-- author edit probe -->\n' >> $(printf '%q' "$AUTHOR_WRITE_FILE")"
  after_sum="$(in_container sha256sum "$AUTHOR_WRITE_FILE" | awk '{print $1}')"

  if [[ "$after_sum" != "$before_sum" ]]; then
    pass "the author can still write to their own manuscript file"
  else
    fail "the author can still write to their own manuscript file"
  fi

  # Restored via docker cp (exact bytes, including the file's own UTF-8
  # content elsewhere in the series) rather than through another shell
  # layer, which would have to re-quote whatever the author just wrote.
  # Mode is restored to what was actually recorded beforehand, not assumed.
  docker cp "$backup" "${CONTAINER}:${AUTHOR_WRITE_FILE}" > /dev/null
  in_container chown novelist:novelist "$AUTHOR_WRITE_FILE"
  in_container chmod "$before_mode" "$AUTHOR_WRITE_FILE"
  restored_sum="$(in_container sha256sum "$AUTHOR_WRITE_FILE" | awk '{print $1}')"
  if [[ "$restored_sum" == "$before_sum" ]]; then
    pass "the manuscript file was restored and its checksum matches again"
  else
    fail "the manuscript file was restored and its checksum matches again"
  fi
}

check_services_active() {
  if as_novelist 'systemctl --user is-active --quiet novel-forge-watcher.service'; then
    pass "the watcher service is active (systemctl --user)"
  else
    fail "the watcher service is active (systemctl --user)"
  fi
  if in_container systemctl is-active --quiet novel-forge-opencode.service; then
    pass "the editor service is active (systemctl, system level)"
  else
    fail "the editor service is active (systemctl, system level)"
    echo "--- systemctl status novel-forge-opencode.service ---"
    in_container systemctl status --no-pager novel-forge-opencode.service || true
    echo "--- recent journal for novel-forge-opencode.service ---"
    in_container journalctl -u novel-forge-opencode.service --no-pager -n 60 || true
    echo "--- ${NF_HEALTH_LOG_FILE:-/var/log/novel-forge-agent/opencode.log} ---"
    in_container tail -n 60 /var/log/novel-forge-agent/opencode.log || true
  fi
}

main "$@"
