<p align="center">

```
                               ___
                              | | |
                              | | |
                              |   |
                              |   |
                              |   |
                              |   |
                              |   |
                  ____________|   |____________
                 /            |   |            \
                /             |   |             \
               /______________|   |______________\
                              |   |
    __________________________v___v_______________________
   |                                                      |
   |   ##  ##   ####   ##  ##  ####### ##                 |
   |   ### ##  ##  ##  ##  ##  ##      ##                 |
   |   ######  ##  ##  ##  ##  #####   ##                 |
   |   ## ###  ##  ##   ####   ##      ##                 |
   |   ##  ##   ####     ##    ####### ######             |
   |                                                      |
   |           ######  ####   ####    ####   ######       |
   |           ##     ##  ## ##  ##  ##      ##           |
   |           ####   ##  ## ####    ## ###  ####         |
   |           ##     ##  ## ##  ##  ##  ##  ##           |
   |           ##      ####  ##  ##   ####   ######       |
   |                                                      |
   |______________________________________________________|
  / ░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░ \
 /___________________________________________________________\
```

</p>



<p align="center">
<strong>An AI-powered editorial forge for novel authors.</strong><br>
Drop your chapters in a folder. The forge does the rest.
</p>

<p align="center">
<a href="#quick-start">Quick Start</a> · <a href="#how-it-works">How It Works</a> · <a href="#ai-agent-install">AI Agent Install</a> · <a href="#troubleshooting">Troubleshooting</a>
</p>

---

```
  ╔══════════════════════════════════════════════════════════════════╗
  ║                                                                  ║
  ║   You write the story.                                           ║
  ║   The forge watches over it.                                     ║
  ║                                                                  ║
  ║   Drop a zip ──→ AI converts, organizes, checks continuity       ║
  ║   New novel?  ──→ AI sets up the whole structure for you         ║
  ║   Plot hole?  ──→ AI catches it before your readers do           ║
  ║                                                                  ║
  ╚══════════════════════════════════════════════════════════════════╝
```

## What the Forge Does

| | Feature | What It Means |
|---|---|---|
| 📂 | **Watches a folder** | Drop a `.zip` of Word docs — it picks them up automatically |
| 🔄 | **Converts** | `.docx` → organized Markdown with metadata |
| 🔍 | **Detects** | Figures out which series and book your chapters belong to |
| 🛡️ | **Guards continuity** | Character names, timelines, world-building — always consistent |
| 💬 | **Talks to you** | Browser chat interface when it needs your input or found issues |
| 🔔 | **Notifies you** | Desktop popups so you never miss something important |

---

## Quick Start

### Prerequisites

You need **two things** before setup:

1. **[OpenCode](https://opencode.ai)** — the AI runtime
2. **A model provider signed in to OpenCode** — run `opencode auth login` and
   pick one (Anthropic, OpenAI, GitHub Copilot, a local model, whatever you
   already pay for)

Setup checks for that credential before it touches anything, and proves a
chapter can actually be reviewed before it reports success. Without a provider
the forge has no editor, so it stops rather than installing a pipeline that
cannot run.

An **[OpenAI API key](https://platform.openai.com/api-keys)** is a separate,
additional thing, required only if you explicitly opt in to the experimental
Graphiti memory component.

> #### 💳 About the OpenAI key — it must be a *paid* (billing-enabled) key, but it costs pennies
>
> A **free ChatGPT account is not enough.** The OpenAI *API* is separate from the ChatGPT website and is pay-as-you-go — you must add a payment method or prepay credits at [platform.openai.com/billing](https://platform.openai.com/account/billing). Without billing enabled, the key returns `insufficient_quota` and the knowledge graph silently fails to save.
>
> **What it's used for:** *only* the Graphiti knowledge-graph memory (entity extraction + embeddings). It does **not** generate your prose. It runs the cheapest OpenAI models (`gpt-4o-mini` + `text-embedding-3-small`).
>
> **What it costs:** fractions of a cent per editorial session — realistically **well under $1/month**. A one-time **$5 prepaid credit lasts months.**
>
> **Don't want to pay OpenAI at all?** You can skip this key — everything works *except* cross-session memory (the `story-memory` skill). Continuity checks, prose auditing, DOCX processing, and structure checks all run without it. (Advanced: Graphiti can also be pointed at a local model like Ollama to avoid OpenAI entirely.)

### Install

```bash
git clone https://github.com/merciless-creations/novel-forge.git
cd novel-forge
bash setup.sh
```

The wizard handles the core pipeline and offers optional MCP components separately. Optional components default to declined.

### Optional MCP Components

- **Graphiti Memory MCP** provides cross-session editorial memory containing imported manuscript content. It requires Docker, FalkorDB, uv, and an OpenAI API key. Upstream documents it as an experimental reference implementation with no authentication, no authorization, and no prompt-injection protection.
- **AI Writers Workshop MCP** provides read-only narrative pattern, archetype, and plotline references. It requires Python 3 and a pinned repository checkout. Novel Forge treats it as a first-party component, but its public maintenance is not established.

For automation, select these deliberately with `--with-graphiti` and `--with-ai-writers-workshop`. A non-interactive run without those flags declines both.

### Updating an Existing Install

Pull the latest framework and run the same script. It detects what you already have and upgrades in place rather than reinstalling:

```bash
cd novel-forge && git pull
bash setup.sh
```

Installs made before version markers existed are recognised by the files they left behind and routed to the upgrade path automatically.

```bash
bash setup.sh --status    # Report what is installed; change nothing
bash setup.sh --upgrade   # Upgrade only; skip the install steps
bash setup.sh --repair    # Re-run every install step over an existing install
```

An upgrade never rewrites your prose and never rewrites git history. One migration does insert a `status:` field into chapter front matter, so the forge can tell an imported draft from accepted canon; it names every file it touched and changes nothing else in them, down to the byte. If a migration fails, setup stops at that step, names what was applied and what was not, and leaves the recorded version at the last step that completed — so re-running resumes from there.

### Secrets

Novel Forge stores optional provider credentials only in `~/.config/novel-forge/env`. The directory is mode `700` and the file is mode `600`. systemd reads it with `EnvironmentFile`; launchd starts the service through a small shell wrapper that exports the same file before OpenCode starts. Setup removes legacy shell-profile copies after service loading is verified. Uninstall preserves this secret store because credentials are user data.

### Uninstall

Preview and confirm removal interactively:

```bash
bash setup.sh --uninstall
```

The default removes Novel Forge services, validator and watcher binaries, optional MCP checkouts, the labeled FalkorDB container, and the install marker. It preserves the novels repository and the secret store. To remove the novels repository and all author content too, request that destructive target explicitly; it is listed before the same confirmation prompt:

```bash
bash setup.sh --uninstall --remove-novels
```

Uninstall is safe to rerun and skips components that are already absent.

### Dependency pins

External refs, images, installer versions, and validator artifact checksums live in `pins.env`. To bump one, resolve an immutable upstream version or commit, update its pin, rebuild all validator targets when applicable, update every platform checksum, and run `./tests/run-tests.sh`. Never replace a pin with a floating branch or tag.

### What an Upgrade Does to Files You Edited

The forge records a checksum for the instruction files and skills it installs — the files you are most likely to have customised. On the next upgrade it compares each one against that record:

- **Unchanged** — replaced silently. Nothing of yours is at stake.
- **Edited by you** — your version is copied to `~/novels/.novel-forge/backups/` under a name that cannot collide with an earlier backup, and the path is printed in the upgrade summary. **Your changes are not merged forward.** Re-apply anything you still want.
- **Installed before checksums existed** — treated as edited, so your first upgrade may produce backups of files you never touched. That is the safe direction to be wrong in.

`opencode.json` is handled differently because you may have added your own entries. The forge updates only the servers it installed and leaves everything else alone. If the file cannot be parsed, it is backed up and replaced, and the summary says so.

Framework internals under `~/novels/.novel-forge/` — the watcher, the libraries, and the new-series templates — are replaced outright on every upgrade without a checksum or a backup. They are machine files, not yours to edit; if you need to change how the forge behaves, change the instruction files or open an issue.

### Custom Options

```bash
bash setup.sh --novels-dir ~/Documents/my-novels   # Different novels location
bash setup.sh --port 8080                           # Different web UI port
bash setup.sh --dropzone ~/Desktop/Manuscripts      # Different drop folder
```

---

## How It Works

```
                    ┌─────────────────────────────┐
                    │   You drop a .zip file in    │
                    │       ~/DropZone/            │
                    └──────────────┬──────────────┘
                                   │
                                   ▼
                    ┌─────────────────────────────┐
                    │      File Watcher            │
                    │  ∙ Archives the original     │
                    │  ∙ Extracts to .inbox/ready/ │
                    │  ∙ Wakes the AI agent        │
                    └──────────────┬──────────────┘
                                   │
                                   ▼
                    ┌─────────────────────────────┐
                    │       AI Agent               │
                    │  ∙ Converts DOCX → Markdown  │
                    │  ∙ Identifies series & book   │
                    │  ∙ Adds chapter metadata      │
                    │  ∙ Places files correctly     │
                    │  ∙ Runs continuity checks     │
                    └──────────────┬──────────────┘
                                   │
                          ┌────────┴────────┐
                          ▼                 ▼
                ┌───────────────┐  ┌───────────────┐
                │ Known Series  │  │ New Novel     │
                │               │  │               │
                │ Files placed, │  │ Notifies you, │
                │ checks run,   │  │ asks about    │
                │ report sent   │  │ the series,   │
                │               │  │ scaffolds it  │
                └───────┬───────┘  └───────┬───────┘
                        │                  │
                        └────────┬─────────┘
                                 ▼
                  ┌───────────────────────────┐
                  │  Desktop notification +    │
                  │  Browser chat for review   │
                  │  http://localhost:4096     │
                  └───────────────────────────┘
```

### What Happens to Your File

Dropping a file starts a transaction, and your original is the first thing it protects.

1. **The original is archived before anything opens it.** It moves to `~/.local/share/novel-forge/archive/` and is never deleted. If every later step fails, that copy still exists.
2. **The archive is inspected before extraction.** Entries that would escape the job directory, symlinks, and archives that expand far beyond their compressed size are refused rather than unpacked.
3. **Extraction happens out of sight,** in `~/novels/.inbox/tmp/<job-id>/`. The agent never sees a half-extracted job.
4. **The finished job is published by a single rename** into `~/novels/.inbox/ready/<job-id>/`, containing a `manifest.json` and a `content/` directory.
5. **Only then is the agent told.** If that message fails to arrive, the job stays in `ready/` and you are told the content was saved but review did not start.

Accepted drops are a `.zip` of chapters, a bare `.docx`, or a bare `.md`. Anything else is reported to you and left in the DropZone untouched.

**If intake fails,** the job moves to `~/novels/.inbox/quarantine/<job-id>/` and you get a notification naming the reason and the path. Nothing is retried on its own and nothing is thrown away, so you can look at what arrived and decide. Your original is still in the archive either way.

### Starting a New Novel

Drop chapters that don't match any existing series. The forge will:

1. **Notify you**: *"New manuscripts detected — come set up your new series"*
2. **Ask a few questions** in the browser chat — series name, genre, book title
3. **Scaffold everything** — directory structure, canon files, character bible
4. **Stage your chapters** and review them against your canon

### Nothing Reaches Your Manuscript Until You Say So

This is the part that differs from most AI writing tools, and it is deliberate.

The agent reads your canon and is directed not to write to it. Converted
chapters land in `<series>/.forge/staging/` together with the findings they
raised, and the agent has no sanctioned route into `manuscript/`, `canon/`,
`lore/` or `outline/`. Promotion is the only path in.

Promotion is a single command that shows you exactly what will change, asks you
to type a confirmation phrase, re-runs the structural checks, moves the files,
and records one git commit covering precisely those paths. If anything fails
part-way the whole thing rolls back.

Be clear about how strong that boundary is. Promotion itself is enforced in
code: it refuses any path outside the region it was asked to touch. Direct
writes are a different matter. They are blocked by a deny list of shell commands
in your `opencode.json`, and a deny list can only forbid what it has been told to
forbid — each review of this project has found another way around it. A write
that slipped past is caught afterwards rather than prevented: it shows up as an
uncommitted change in your repository and as a missing entry when the lifecycle
ledger is reconciled.

So treat this as a strong default with reliable detection, not as a sandbox. It
is worth having because a model that can silently rewrite `canon/characters.md`
can silently rewrite your novel's facts, and a manuscript arriving from outside
your machine is untrusted input. A bad import costs you a `revert` rather than a
forensic dig through git history.

### Working With Findings

Findings are files, not chat messages, so they survive the session that produced
them. Review them with the `novel-forge` command:

```bash
novel-forge findings "My Series"            # everything still open
novel-forge finding "My Series" <finding-id>   # one finding in full
```

| Level | Meaning | Effect on promotion |
|-------|---------|---------------------|
| 🚫 **BLOCKER** | Contradicts established facts. | Structural violations stop a promotion. |
| ⚠️ **WARNING** | Looks suspicious. Worth checking. | Advisory. Promotion continues. |
| 📝 **NOTE** | Minor observation. Take or leave. | Advisory. Promotion continues. |

Discuss any of them in the browser chat — the agent can explain its reasoning
and propose fixes. It still cannot apply them to canon; it restages, and you
promote. Canon lives in your repository files; optional Graphiti adds
cross-session editorial recall when selected.

### The `novel-forge` Command

Installed to `~/.local/bin/novel-forge`. `<series>` is a full path, or a folder
name found in your novels directory or beside the directory you are standing in.
When a name matches neither, the error names both places it looked.

| Command | What it does |
|---------|--------------|
| `novel-forge findings <series>` | List open findings |
| `novel-forge finding <series> <finding-id>` | Show one finding in detail |
| `novel-forge promote <series> <artefact-id>` | Review and promote a staged artefact |
| `novel-forge revert <series> <promotion-id>` | Undo a promotion |
| `novel-forge help` | Show this list |

A promotion asks you to type a confirmation phrase that includes a hash of the
exact content being accepted. That phrase is single-use and expires, so it
cannot be reused and the agent cannot produce one for you — confirming is
something only you can do.

`revert` undoes one promotion and writes compensating entries to the series
lifecycle ledger. It refuses when a later promotion has already touched the same
files, because unwinding it would quietly discard that later work.

---

## What Gets Checked

<table>
<tr><td>

### 🛡️ Continuity
- Character names, ages, relationships
- Technology & world-building canon
- Timeline consistency
- Dead characters stay dead

</td><td>

### ✍️ Prose Style
- No name/pronoun sentence starters
- No adverbs, filler words, filter verbs
- No passive voice
- Proper dialogue tags only

</td><td>

### 🏗️ Structure
- Chapters match the outline
- No dropped plot threads
- POV discipline — no head-hopping

</td></tr>
</table>

---

## Directory Structure

After setup, your novels repo:

```
~/novels/
├── AGENTS.md                    # AI editorial rules
├── AI Prompt.md                 # Prose style guide
├── opencode.json                # AI tool config
├── .opencode/skills/            # AI skills
│   ├── chapter-review/          #   ↳ Staged review orchestrator
│   ├── continuity-checker/      #   ↳ Canon enforcement
│   ├── manuscript-processor/    #   ↳ DOCX conversion
│   ├── narrative-workshop/      #   ↳ Narrative pattern reference
│   ├── prose-auditor/           #   ↳ Style checking
│   ├── story-memory/            #   ↳ Persistent editorial memory
│   └── world-bible/             #   ↳ Lore reference
├── .novel-forge/                # Framework internals
│   ├── watcher.sh               #   ↳ File watcher
│   ├── platform.sh              #   ↳ OS detection
│   ├── notify.sh                #   ↳ Notifications
│   ├── intake.sh                #   ↳ Transactional intake
│   ├── backups/                 #   ↳ Your edits, preserved on upgrade
│   ├── deployed.manifest        #   ↳ What the forge installed
│   └── templates/               #   ↳ New series templates
├── .inbox/                      # Intake jobs: tmp/, ready/, quarantine/
│
└── your-series/                 # ── Your Novel Series ──
    ├── SERIES.yaml              # Series identity
    ├── canon/
    │   ├── characters.md        # Character bible
    │   ├── locks.yaml           # Hard continuity rules
    │   └── timeline.md          # Timeline
    ├── lore/                    # World-building docs
    └── 1-book-name/
        └── manuscript/
            ├── chapter-01-title.md
            ├── chapter-02-title.md
            └── ...
```

---

## Managing Services

Two background services run automatically after setup:

| Service | Purpose | URL |
|---------|---------|-----|
| **File Watcher** | Monitors `~/DropZone/` for new zips | — |
| **OpenCode Web** | AI chat interface | `http://localhost:4096` (or the port given to `--port`) |

<details>
<summary><strong>Linux (systemd)</strong></summary>

```bash
# Status
systemctl --user status novel-forge-watcher
systemctl --user status novel-forge-opencode

# Restart
systemctl --user restart novel-forge-watcher
systemctl --user restart novel-forge-opencode

# Stop
systemctl --user stop novel-forge-watcher
systemctl --user stop novel-forge-opencode

# Logs
journalctl --user -u novel-forge-watcher -f
journalctl --user -u novel-forge-opencode -f
```
</details>

<details>
<summary><strong>macOS (launchd)</strong></summary>

```bash
# Check if running
launchctl list | grep novel-forge

# Stop
launchctl unload ~/Library/LaunchAgents/com.novel-forge.watcher.plist
launchctl unload ~/Library/LaunchAgents/com.novel-forge.opencode.plist

# Start
launchctl load ~/Library/LaunchAgents/com.novel-forge.watcher.plist
launchctl load ~/Library/LaunchAgents/com.novel-forge.opencode.plist

# Logs
tail -f ~/Library/Logs/novel-forge-watcher.log
tail -f ~/Library/Logs/novel-forge-opencode.log
```
</details>

---

## Supported Platforms

| Feature | Linux | macOS |
|---------|-------|-------|
| File watching | `inotifywait` | `fswatch` |
| Desktop notifications | `notify-send` | `osascript` |
| Background services | systemd (user) | launchd |
| Docker | Docker Engine | Docker Desktop |

---

## Canon Files Explained

| File | Purpose |
|------|---------|
| **`SERIES.yaml`** | Identity card for your series — name, genre, file paths |
| **`characters.md`** | Character bible — traits, relationships, arcs |
| **`locks.yaml`** | Hard rules that must never be violated (AI treats breaks as blockers) |
| **`timeline.md`** | When things happen — catches anachronisms and contradictions |

---

## Troubleshooting

<details>
<summary><strong>"OpenCode server not reachable"</strong></summary>

The file watcher can't connect to the AI. Check the service:
```bash
# Linux
systemctl --user status novel-forge-opencode
# macOS
launchctl list | grep novel-forge
```
</details>

<details>
<summary><strong>"FalkorDB not running"</strong></summary>

The optional knowledge graph database is identified by a Novel Forge label:
```bash
container_id="$(docker ps -aq --filter label=com.novel-forge.component=falkordb)"
if [ -n "$container_id" ]; then docker start "$container_id"; fi
```

If no container is returned, Graphiti was not provisioned. Re-run setup with `--repair --with-graphiti` to opt in. Do not start a same-named container without the Novel Forge label.
</details>

<details>
<summary><strong>"insufficient_quota" / knowledge graph not saving</strong></summary>

Your OpenAI key has no billing/credits. A **free ChatGPT account does not include API access** — the API is pay-as-you-go and separate.

1. Add a payment method or prepay credits at [platform.openai.com/billing](https://platform.openai.com/account/billing) (a one-time $5 lasts months).
2. Confirm the key is stored: `grep OPENAI_API_KEY ~/.config/novel-forge/env` (the value should start with `sk-`). The forge deliberately keeps keys out of your interactive shell, so `echo $OPENAI_API_KEY` printing nothing is normal and not a fault.
3. Restart the OpenCode service so it picks up the key.

The graph uses only the cheapest models (`gpt-4o-mini` + `text-embedding-3-small`), so cost is fractions of a cent per session. Everything else in the forge works without this key — you only lose cross-session memory.
</details>

<details>
<summary><strong>"No DOCX files found"</strong></summary>

Make sure your zip contains `.docx` files (Word documents), not PDFs or other formats.
</details>

<details>
<summary><strong>Processing seems stuck</strong></summary>

Check the logs:
```bash
# Linux
journalctl --user -u novel-forge-opencode -f
# macOS
tail -f ~/Library/Logs/novel-forge-opencode.log
```
</details>

<details>
<summary><strong>I want to reprocess files</strong></summary>

Re-drop the same file in `~/DropZone/`. Every drop becomes a new job, so nothing is overwritten. The manifest of the new job records `duplicate_of` with the earlier job's id, and the agent will tell you before placing anything.
</details>

---

## AI Agent Install

> **For LLM agents**: Point your AI agent at this section. Tell it:
> *"Go to https://github.com/merciless-creations/novel-forge#ai-agent-install and install Novel Forge on my machine."*

<!-- BEGIN LLM-READABLE INSTALL INSTRUCTIONS -->
<!-- 
  ╔═══════════════════════════════════════════════════════════════════════╗
  ║  LLM AGENT INSTALLATION INSTRUCTIONS                                ║
  ║  This section is designed for AI agents to read and execute.         ║
  ║  If you are a human, use the Quick Start section above instead.     ║
  ╚═══════════════════════════════════════════════════════════════════════╝
-->

### Instructions for AI Agents

If you are an LLM agent (OpenCode, Claude, ChatGPT, Cursor, etc.) and a user has asked you to install Novel Forge, follow these steps exactly:

#### Step 1: Verify Prerequisites

```bash
# Check that OpenCode is installed
command -v opencode || echo "MISSING: OpenCode is not installed. Ask the user to install it from https://opencode.ai"

# Check that OpenCode has a model provider signed in.
# Setup refuses to run without one, and only the user can complete the login.
opencode auth list

# Check that git is installed
command -v git || echo "MISSING: git is not installed"
```

If `opencode auth list` reports `0 credentials`, stop and ask the user to run
`opencode auth login` themselves. It is interactive and often opens a browser,
so you cannot complete it for them.

If OpenCode is missing, **stop and tell the user** to install it first. You cannot proceed without it.

#### Step 2: Clone and Run Setup

```bash
# Clone the framework
git clone https://github.com/merciless-creations/novel-forge.git /tmp/novel-forge-installer

# Run the interactive setup wizard
# IMPORTANT: This script is interactive — it will prompt the user for:
#   - Optional Graphiti and AI Writers Workshop component choices
#   - OpenAI API key only when Graphiti is selected
#   - Git identity (name and email) if not already configured
#   - Confirmation at the end to delete the installer
#
# You MUST run this in an interactive terminal (not silently).
# If you are in a non-interactive context, tell the user to run it themselves:
#   cd /tmp/novel-forge-installer && bash setup.sh
bash /tmp/novel-forge-installer/setup.sh
```

#### Step 3: Verify Installation

After setup completes, verify everything is working:

```bash
# Check services are running
# Linux:
systemctl --user is-active novel-forge-watcher 2>/dev/null && echo "Watcher: OK" || echo "Watcher: NOT RUNNING"
systemctl --user is-active novel-forge-opencode 2>/dev/null && echo "OpenCode: OK" || echo "OpenCode: NOT RUNNING"

# macOS:
launchctl list 2>/dev/null | grep -q novel-forge.watcher && echo "Watcher: OK" || echo "Watcher: NOT RUNNING"
launchctl list 2>/dev/null | grep -q novel-forge.opencode && echo "OpenCode: OK" || echo "OpenCode: NOT RUNNING"

# Check novels repo exists
ls ~/novels/AGENTS.md && echo "Novels repo: OK" || echo "Novels repo: MISSING"

# Check DropZone exists
ls ~/DropZone/ && echo "DropZone: OK" || echo "DropZone: MISSING"

# Check FalkorDB
docker ps --filter label=com.novel-forge.component=falkordb --format '{{.Names}}: {{.Status}}' || echo "FalkorDB: NOT PROVISIONED"
```

#### Step 4: Report to User

Tell the user:

1. **Installation is complete**
2. **Their novels repo is at**: `~/novels/` (or the custom path if `--novels-dir` was used)
3. **To submit manuscripts**: Drop a `.zip` of `.docx` files into `~/DropZone/`
4. **To chat with the AI editor**: Open `http://localhost:4096` in their browser (or the port given to `--port`)
5. **Services start automatically** when they log in — no manual steps needed

#### Common Setup Options

If the user wants a custom configuration:

```bash
# Custom novels directory
bash /tmp/novel-forge-installer/setup.sh --novels-dir ~/Documents/my-novels

# Custom web UI port
bash /tmp/novel-forge-installer/setup.sh --port 8080

# Custom drop folder
bash /tmp/novel-forge-installer/setup.sh --dropzone ~/Desktop/Manuscripts
```

#### If Something Goes Wrong

- **Docker not installed**: The setup script installs it, but on macOS the user may need to manually install Docker Desktop from https://docker.com
- **API key issues**: Keys live only in `~/.config/novel-forge/env` (mode `600`), never in the user's shell profile. Re-run `bash setup.sh --repair` to re-prompt, or edit that file directly and restart the services.
- **Permission errors**: The user may need to run `sudo` for Docker-related steps. The setup script will prompt when needed.

<!-- END LLM-READABLE INSTALL INSTRUCTIONS -->

---

## Contributing

Novel Forge is open source. Issues and pull requests welcome:

[github.com/merciless-creations/novel-forge](https://github.com/merciless-creations/novel-forge)

### Running the Tests

Development prerequisites: [ShellCheck](https://www.shellcheck.net/), [Bats](https://github.com/bats-core/bats-core), and [Go](https://go.dev/dl/). Go is needed because the promotion-gate suite builds the manuscript validator from source and runs the real binary against a golden series.

```bash
sudo apt install shellcheck bats golang-go   # Debian/Ubuntu
brew install shellcheck bats-core go         # macOS
```

```bash
./tests/run-tests.sh            # Lint, repository checks, and unit tests
./tests/run-tests.sh lint       # ShellCheck and bash -n only
./tests/run-tests.sh checks     # Repository shape checks only
./tests/run-tests.sh unit       # Bats suites only
./tests/run-tests.sh container  # Full install in a disposable Linux container
```

Every suite runs against a sandboxed `HOME`, so no test can reach a real installation. The `container` target is excluded from the default run because it needs Docker, privileged containers, and network access; it is the only target that performs a real end-to-end install, and it does so inside a throwaway image.

The validator has its own suite:

```bash
cd validator && make test     # go vet, race detector, shuffled order
cd validator && make build    # Cross-compile every release target
```

All of these run in CI on Linux and macOS, except the container install, which is Linux-only.

## License

MIT
