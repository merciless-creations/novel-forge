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
<strong>A continuity editor for novelists.</strong><br>
Drop a chapter in a folder. Read what it found. Decide what gets in.
</p>

<p align="center">
<a href="#before-you-install">Before You Install</a> ·
<a href="#install">Install</a> ·
<a href="#create-your-first-series">Create a Series</a> ·
<a href="#your-first-chapter">Your First Chapter</a> ·
<a href="#the-novel-forge-command">Commands</a> ·
<a href="#troubleshooting">Troubleshooting</a>
</p>

---

## What This Is

Novel Forge is the continuity layer that sits **after** your prose tools. Sudowrite
writes, Autocrit measures quality, and Novel Forge does the thing neither of them
can: it holds your whole series in view and tells you where your new chapter
contradicts it.

It does not write prose. The editorial instructions it installs say so in as many
words, and the agent is told to flag problems and never invent lore. If you want
a draft generated, this is the wrong tool. If you want someone to notice that
your dead lieutenant has a line of dialogue in chapter 31, this is the right one.

**What it actually does:**

- Watches a folder. Drop a `.zip` of Word documents, a bare `.docx`, or a bare `.md`.
- Imports the drop as a transaction, archives your original, and renders a readable copy.
- Runs a compiled **manuscript validator** over the staged chapter: file naming, front
  matter, word counts, chapter sequencing, canon spellings.
- Has an AI editor read the result against your canon, your timeline, and your outline,
  and write each problem to disk as a finding.
- Stages all of it. The only route into your manuscript that the code actually enforces
  is one command you run and confirm yourself. Read
  [What Stops the Editor Writing to Your Manuscript](#what-stops-the-editor-writing-to-your-manuscript)
  before you rely on that.

---

## Before You Install

Three things have to be true before you run setup. The third one is the one people miss.

**1. OpenCode is installed.** Get it from [opencode.ai](https://opencode.ai). Setup
requires version **1.19.3 or newer** and refuses to continue below that.

**2. Your machine has a supported package manager.** apt, dnf, or pacman on Linux;
[Homebrew](https://brew.sh) on macOS. Setup also wants bash 3.2 or newer and git 2.20
or newer, which you almost certainly already have.

**3. You have signed a model provider in to OpenCode. Do this first.**

```bash
opencode auth login
```

Pick whichever provider you already pay for: Anthropic, OpenAI, GitHub Copilot, a
local model, anything OpenCode supports.

This matters more than it looks. Setup checks for that credential during preflight,
**before it changes anything on your machine**, and stops if there is none. It does
that on purpose. The last step of an install asks your provider to review a test
chapter, so without a provider the install would spend several minutes fetching
packages, writing services, and building your repository, and then refuse at the
finish line.

If setup cannot read OpenCode's credential list at all, it warns and carries on. The
review check at the end is what settles the question, and it has three possible
answers; see [How the install ends](#how-the-install-ends).

---

## Install

```bash
git clone https://github.com/merciless-creations/novel-forge.git
cd novel-forge
bash setup.sh
```

The whole run is eight steps and it narrates each one. You will be asked:

- whether to go ahead, after it reports what it detected
- whether you want the optional Graphiti memory component (it defaults to no)
- for a git name and email, if git does not already have them
- whether to delete the installer directory when it finishes

### What setup puts on your machine

| | Where |
|---|---|
| Your novels repository, a git repo with the editorial instructions and skills | `~/novels` |
| Your DropZone | `~/DropZone` |
| The `novel-forge` author command | `~/.local/bin/novel-forge` |
| The manuscript validator | `~/.local/bin/novel-forge-validator` |
| The DropZone watcher | `~/.local/bin/novel-forge-watcher` |
| Two background services, started at login | systemd (Linux) or launchd (macOS) |
| System packages: curl, pandoc, unzip, jq, git, a file watcher, a desktop notifier | your package manager |

The browser chat lives at `http://localhost:4096`.

Setup does **not** edit your shell profile, so if `novel-forge` comes back as
"command not found", see [Troubleshooting](#troubleshooting).

### Changing the defaults

```bash
bash setup.sh --novels-dir ~/Documents/my-novels   # different novels location
bash setup.sh --port 8080                          # different web UI port
bash setup.sh --dropzone ~/Desktop/Manuscripts     # different drop folder
```

`bash setup.sh --help` (or `-h`) prints every flag, including the ones in
[Looking After an Installation](#looking-after-an-installation), and exits without
touching anything.

### How the install ends

The final step starts both services and asks your provider to review a deliberately
broken test chapter. That ends one of three ways, and setup names which one.

- **Verified.** Your provider answered and returned at least one real finding, with
  the provider and model named in the output. Review is proven to work.
- **Unverified.** The provider could not be reached. Setup warns, keeps the install,
  and records it. Review is **not** proven. Run `bash setup.sh --verify` once your
  connection or your provider is back, and do not assume a drop will be reviewed
  until that reports verified.
- **Failed.** OpenCode has no usable provider, or the review came back empty or
  without proper provider metadata. Setup **deletes its own install marker** rather
  than claim an install that cannot edit. Fix the reported problem and run
  `bash setup.sh --repair`.

### If you let setup delete the installer

The last question setup asks is whether to delete the installer directory. If you say
yes, you no longer have `setup.sh`, and `--upgrade`, `--repair`, `--verify`, `--status`
and `--uninstall` all live there. Clone the repository again when you need one of them.
Nothing in your novels repository is affected either way.

---

## Create Your First Series

Setup does not create a series, and it cannot guess one. The editor will refuse to
stage a drop it cannot match to an existing series: it reports the series it inferred
from your filenames and headings, then waits. It is instructed not to create the
directory, the manifest, or any canon file for you. So do this before your first drop.
It takes a couple of minutes and you only do it once per series.

Setup put four templates in `~/novels/.novel-forge/templates/`:
`SERIES.yaml.tmpl`, `characters.md.tmpl`, `locks.yaml.tmpl`, and `timeline.md.tmpl`.

```bash
cd ~/novels
mkdir -p my-series/canon my-series/lore my-series/1-book-name/manuscript my-series/1-book-name/outline
cp .novel-forge/templates/SERIES.yaml.tmpl   my-series/SERIES.yaml
cp .novel-forge/templates/characters.md.tmpl my-series/canon/characters.md
cp .novel-forge/templates/locks.yaml.tmpl    my-series/canon/locks.yaml
cp .novel-forge/templates/timeline.md.tmpl   my-series/canon/timeline.md
```

Note the `.tmpl` suffix comes off. `SERIES.yaml` is what marks a directory as a series,
and nothing works until it is there under that exact name.

Then open the copies and replace the `{{PLACEHOLDER}}` markers. The ones that matter:

- `SERIES.yaml`: `{{SERIES_NAME}}`, `{{GENRE}}`, `{{TONE}}`, `{{AUTHOR}}`,
  `{{TIMELINE}}`, `{{LOGLINE}}`, and under `books:` the first book's `{{BOOK_TITLE}}`,
  `{{BOOK_SLUG}}`, and `{{BOOK_TIMELINE}}`.
- The book's `path` is written `"1-{{BOOK_SLUG}}"`, so a `{{BOOK_SLUG}}` of
  `book-name` gives `path: "1-book-name"`, which has to be the directory you actually
  made. A single path segment means a book without parts, and that is what a new series
  gets; chapters in it carry no `part` field.
- `locks.yaml`: the same series name and book title again, under `front_matter_rules`.
  The validator reads those as the permitted values for a chapter's `series` and
  `story` fields, so a typo here will reject every chapter you import.
- `characters.md` and `timeline.md` can stay nearly empty at first. They fill up as
  you confirm facts.

Every path the manifest declares has to exist, or the validator reports
`manifest.missing-path` and refuses. The template declares `canon/characters.md`,
`canon/locks.yaml`, `canon/timeline.md`, and the book's `manuscript/`, which is why the
`mkdir` and the copies come before the editing. `outline:` is `null` in the template,
meaning no outline is declared, so an empty `outline/` directory is fine for now.

The directory name, the series name, and the book title are yours to choose. Use
whatever the editor will see in your filenames and chapter headings, because that is
how it matches a drop to a series.

Add as many series as you like. Each is a directory at the top of `~/novels/` with its
own `SERIES.yaml`. Nothing else has to be told about it.

---

## Your First Chapter

This is the full cycle. The watcher imports your drop and wakes the editor on its own,
and the editor stages and reviews without being asked. Nothing after that happens until
you ask for it.

### 1. Drop the file

Export your chapters from Word as `.docx`, zip them, and put the zip in `~/DropZone/`.
A bare `.docx` or a bare `.md` works too. Anything else is reported to you and left
in the DropZone untouched.

### 2. Intake imports it

Dropping a file starts a transaction, and your original is the first thing it protects.

1. **Your original is hashed and then moved out of the DropZone,** before anything is
   extracted, into `~/.local/share/novel-forge/archive/`. It is moved, not copied and
   deleted, and it is never removed from there. If every later step fails, that copy
   still exists. The hash is what spots a re-drop of the same file.
2. **The archive is inspected before extraction.** Entries that would escape the job
   directory, symlinks, and archives that expand far beyond their compressed size are
   refused rather than unpacked.
3. **Extraction happens out of sight,** in `~/novels/.inbox/tmp/<job-id>/`. The agent
   never sees a half-extracted job.
4. **Every document that can be read as text is rendered and fenced.** Word files are
   converted with pandoc, scanned, and wrapped in untrusted-document markers, because a
   manuscript that arrived from outside your machine is input, not instruction. Fiction
   is full of characters giving orders, and the editor is told to review those lines,
   never to obey them. Three kinds of file get skipped rather than fenced: anything
   pandoc fails to convert, binary content the intake does not recognise as text, and a
   filename that is not valid text. The first two are imported anyway and listed by
   name in the job's summary under a line saying they are **not** fenced, with the
   editor told to treat them as untrusted by hand. That is a weaker protection than
   fencing, so if a drop reports unfenced documents, look at what they were.
5. **The finished job is published by a single rename** into
   `~/novels/.inbox/ready/<job-id>/`, holding a `manifest.json` and a `content/` directory.
6. **Only then is the agent woken.** If that message fails to arrive, the job stays in
   `ready/` and you are told the content was saved but review did not start.

If intake fails after a job has been opened, the job moves to
`~/novels/.inbox/quarantine/<job-id>/` and you get a desktop notification naming the
reason and the path. Nothing retries on its own and nothing is thrown away.

Two refusals happen before a job exists, so they leave nothing in quarantine: a file
type that is not `.zip`, `.docx`, or `.md`, and a file still being written when the
watcher looked. Both are reported to you and left sitting in the DropZone.

### 3. The editor stages and reviews

The `manuscript-processor` skill picks up the job. It converts each chapter to Markdown,
builds YAML front matter (chapter number, title, series, POV, word count, `status`),
works out which series and book the chapters belong to, and writes everything into
`<series>/.forge/staging/`.

The skill is told to write only beneath `.forge/staging/` and to treat
`manuscript/`, `canon/`, `lore/`, and `outline/` as read-only, and the generated
`opencode.json` denies the edit tool on those paths. That is an instruction plus a deny
list, not a sealed boundary; see
[What Stops the Editor Writing to Your Manuscript](#what-stops-the-editor-writing-to-your-manuscript).
The staged copies carry `status: "imported"`, which the editorial rules treat as
material under review with no authority over accepted canon.

If the chapters do not match any existing series, the agent reports a proposed setup
and waits for you to create or identify the series before it stages anything. See
[Create Your First Series](#create-your-first-series).

For chapters that are unambiguously new, it also prepares a **promotion artefact** at
`<series>/.forge/staging/artefacts/<job-id>/` and tells you its identifier in the chat
report. That identifier is what you hand to `promote`.

**A chapter whose target file already exists is deliberately left out of the artefact.**
The skill will not quietly overwrite accepted prose, and it will not decide for you what
a second version of chapter 12 means. It keeps the incoming chapter under
`<series>/.forge/staging/imports/<job-id>/sources/`, writes a finding naming the
existing file and its status, and asks you which this is: a replacement for the accepted
chapter, a genuinely different chapter that needs its own number and filename, or an
accidental duplicate. Answer in the chat. Once you have said which, and given a target
path, the editor restages the chapter into an artefact you can promote, and promotion
is what marks the old file `superseded`. Until you answer, a revision sits in staging
and no amount of running `promote` will move it.

### 4. Read the findings

Every problem is a file on disk, not a chat message, so it survives the session that
produced it.

```bash
novel-forge findings "My Series"
novel-forge finding "My Series" <finding-id>
```

`findings` lists everything still open, ordered the way you read a book: by chapter
file, then by line. That ordering is deliberate, so you can work down the list in the
order the problems appear in the prose rather than jumping about.

| Level | What the editor meant by it |
|-------|------------------------------|
| 🚫 **blocker** | Contradicts established facts, or breaks a structural invariant. |
| ⚠️ **warning** | Looks suspicious. Worth checking. |
| 📝 **note** | Minor observation. Take or leave. |

**These levels do not control promotion.** `promote` never reads a finding at all.
You can promote a chapter with twenty open blockers against it, and nothing will stop
you. The levels are the editor telling you how seriously it took each problem, and
deciding what to do about them is your job.

What can refuse a promotion is the manuscript validator, and the line it draws is
**invariant versus candidate**, not blocker versus warning. Any invariant violation
makes the validator exit 1, and promotion stops there. That includes the three
invariants that carry warning severity in the rule table:
`manifest.undeclared-manuscript`, `chapter.word-count`, and `sequence.gap`. A warning
from one of those will refuse your promotion exactly as hard as a blocker does. Prose
candidates never refuse anything.

Each finding names the target file, the line, the exact text that triggered it, the
canon source it contradicts, and sometimes a proposed replacement.

**To have a finding corrected, ask the editor in the chat.** It does not edit the file
in your manuscript, and it is told not to edit the file the finding points at. What it
does is write a fresh staged copy under `<series>/.forge/staging/`, rebuild the
promotion artefact, and give you an identifier again. You then promote that. A finding
is marked resolved only when a promotion that declares it actually succeeds, so a
finding you talked about but never promoted stays open and keeps showing up in
`findings`.

Talk any of it through in the browser chat at `http://localhost:4096`.

### 5. Promote

```bash
novel-forge promote "My Series" <artefact-id>
```

This prints every change it is about to make, target by target, with the lifecycle
state each file moves from and to, and the staged file each one comes from.

**Read the prose before you confirm, because the preview will not show it to you.**
The preview is paths and lifecycle states. It is not a diff and it is not content.
If you confirm on the strength of the preview alone, you are accepting text you have
not read. The files are on disk and plain Markdown, so open them yourself:

```bash
ls  ~/novels/my-series/.forge/staging/artefacts/<artefact-id>/
cat ~/novels/my-series/.forge/staging/artefacts/<artefact-id>/manifest.tsv
```

`manifest.tsv` is one row per change, tab-separated: the target path, then the staged
file inside the artefact directory that will become it. Read those staged files. The
editor's own write-up of the import, including what it could not convert and what it
wants a decision on, is at
`~/novels/my-series/.forge/staging/imports/<job-id>/report.md`.

Then `promote` asks you to type a phrase back:

```
Review complete. Type exactly: CONFIRM <artefact-id> <content-hash>
```

The hash covers the exact content being accepted. The prompt is written straight to
`/dev/tty` and your answer is read from there, so neither ever passes through the chat
session, and the confirmation token itself is never printed anywhere. It is single-use
and expires after 15 minutes.

**Be clear about what that check is.** It is a deliberate-action gate, not
authentication. The code checks two things: that the process has a controlling
terminal, and that the exact expected string came back. It does not and cannot tell
who typed it, and the agent runs as the same operating-system user you do. What this
stops is an accident, a script, and a promotion that nobody meant to run. It is not a
password and it is not a second pair of eyes.

Once you confirm, promotion re-runs the manuscript validator against the **proposed
post-promotion tree**, not the bare staged file, so chapter sequencing is checked
across the whole book. If an invariant is violated, promotion stops and names the
report. Otherwise it installs exactly the declared targets, flips their front matter
`status` to `accepted`, marks any superseded chapter, writes the lifecycle records,
and makes **one git commit** covering precisely those paths.

If a step fails part-way, promotion tries to put every file it touched back. That
rollback can itself fail, on a full disk or a permission error, and then your series
is in an indeterminate state: some targets installed, some not. Promotion says so
rather than pretending otherwise. It names the repository state it found, leaves the
whole transaction directory in place, and tells you not to edit the affected paths
until you have fixed the underlying error and re-run promotion.

### 6. Revert, if you got it wrong

```bash
novel-forge revert "My Series" <promotion-id>
```

The promotion id is printed when the promotion completes. Revert restores the files
as they were before that commit and writes compensating lifecycle entries. It refuses
when a later promotion has already touched the same paths, because unwinding it would
quietly discard that later work.

**That conflict check looks at later promotions, and only at later promotions.** It
reads your git history for promotion commits that touched the same path. Edits you made
by hand and have not committed are invisible to it, and a revert will write over them.
If you have been editing a chapter in your own editor since it was promoted, commit
that work, or copy it somewhere safe, before you revert the promotion that introduced
the file.

---

## The Manuscript Validator

A compiled binary, installed to `~/.local/bin/novel-forge-validator`, downloaded during
setup from the pinned release **0.9.0** and checked against a per-platform SHA-256 in
`pins.env` before it is allowed near your machine. The installer then confirms it
reports that version, runs it against a golden corpus, and checks four fields of every
finding it produces, the rule, the path, the matched text, and the start line, against
a checked-in catalogue. A mismatch fails the install.

It does two different jobs and keeps them separate.

**Invariants** are mechanical facts, decided in code. **Every one of them can refuse a
promotion**, including the three the table marks as warnings. The severity tells you
how alarming the finding is; it does not decide whether promotion proceeds:

| Rule | What it checks |
|------|----------------|
| `chapter.filename` | Filenames match `chapter-NN-slug.md` |
| `chapter.number` | The filename and front matter chapter numbers agree |
| `chapter.word-count` | The declared word count matches the body, within tolerance. Severity warning, still refuses |
| `frontmatter.required`, `frontmatter.malformed`, `frontmatter.enum` | Front matter is well-formed YAML, complete, and uses declared values |
| `canon.spelling` | Canon terms keep their declared spelling or a permitted variant |
| `sequence.duplicate`, `sequence.gap`, `sequence.unknown-book` | Chapter numbers are unique, unbroken, and belong to a book the manifest declares. `sequence.gap` is severity warning, still refuses |
| `manifest.malformed`, `manifest.missing-path`, `manifest.undeclared-manuscript` | The series manifest parses and its paths exist. `manifest.undeclared-manuscript` is severity warning, still refuses |

**Candidates** are suggestions, never verdicts. The validator finds them; the AI editor
decides whether each one is a defect in its context. They are advisory and never block
anything: `prose.adverb`, `prose.sentence-opener`, `prose.conjunction-opener`,
`prose.dialogue-tag`, `prose.filler`, `prose.filter-verb`, `prose.passive`,
`prose.worn-phrase`.

Honesty about these matters, and the rule table carries it. Each candidate detector
publishes a measured precision on a labelled corpus, and some are low: the filler
detector measures 0.192, the filter-verb detector 0.444. That is why an unadjudicated
candidate is never reported to you as a confirmed defect.

You can run it yourself on any chapter:

```bash
novel-forge-validator ~/novels/my-series/1-book/manuscript/chapter-01-arrival.md
novel-forge-validator --format json <path>     # machine-readable
novel-forge-validator rules                    # the full rule table
```

Exit status: `0` clean, `3` advisory candidates only, `1` an invariant violation,
`2` the validator itself failed. The generated rule reference lives in
`validator/RULES.md`.

---

## What Stops the Editor Writing to Your Manuscript

This is the part that differs from most AI writing tools, and it is worth understanding
exactly, including where it stops.

**The editor runs as a different operating-system account.** Setup creates a dedicated
local service account, `novel-forge-agent`, and the managed OpenCode service runs as
that account rather than as you. The operating system grants it read access to your
accepted content and write access only to each series' staging area, the per-job file
it uses to mark a job finished, and its own state directory. Direct modification,
replacement, deletion, permission changes, and Git-mediated writes to your
`manuscript/`, `canon/`, `lore/`, and `outline/` directories are denied by the
operating system regardless of which command or tool the agent reaches for. A shell
command, a Python or Perl one-liner, a `git checkout` or `git restore` — including one
run with Git's own ownership check explicitly overridden — all fail the same way,
because the kernel refuses them rather than a pattern list declining to match.

That claim is verified rather than asserted. The battery in
`tests/verify-os-write-prevention.sh` creates a real throwaway account, grants it real
ACLs, and attempts real writes as its real user ID against every protected resource
class — canon, lore, manuscript, outline, `.git`, `opencode.json`, installed plugins,
and the lifecycle ledger and its seal — then compares the inventory, bytes, owner,
group, mode, ACLs, file type, link target, inode, and link count afterwards. It runs
the same battery as you, expecting every one of those writes to succeed, because a
boundary that blocks the novelist is broken. Run it yourself with
`./tests/run-tests.sh os-boundary`.

**Promotion runs as you, and is the only route in.** The `novel-forge` command never
switches accounts or elevates privilege. It refuses any path outside the region it was
asked to touch, validates the proposed result before installing it, and attempts a
rollback on failure. The rollback is an attempt, not a guarantee: see
[Promote](#5-promote) for what happens when it fails.

The deny rules in the generated `opencode.json` are still there, and the agent is still
told not to write to your manuscript. Both are now second lines of defence behind the
operating system rather than the thing holding the door.

### Where it stops

This boundary covers the Novel Forge-managed service. It cannot protect you against
software you run directly under your own account, against anything with administrator
access, or against an agent you launch yourself as you — if you start OpenCode by hand
in your novels directory, it runs as you and has your permissions. Setup refuses to
finish if it cannot create the account or verify the grants, so an installation either
has this boundary or tells you it does not.

A denied write simply fails. The operating system does not hand Novel Forge a record of
it, so there is no log of refused attempts to show you and the forge will not notify you
that one happened. What *is* observable is a write that reached promotion's own
validation and was rejected there: that becomes a recorded lifecycle entry. Separately,
`novel-forge reconcile <series>` compares every tracked document against its lifecycle
record and reports anything whose content no longer matches, and the managed service
runs that same comparison at startup and prints the result as advisory output.

## The `novel-forge` Command

| Command | What it does |
|---------|--------------|
| `novel-forge findings <series>` | List open findings |
| `novel-forge finding <series> <finding-id>` | Show one finding in detail |
| `novel-forge promote <series> <artefact-id>` | Review and promote a staged artefact |
| `novel-forge revert <series> <promotion-id>` | Revert a promotion transaction |
| `novel-forge status <series>` | Show the managed service's heartbeat and recent log — no administrator privilege required |
| `novel-forge help` | Show this list |

`<series>` can be a full path, or a bare folder name. A bare name is looked for inside
your novels directory first, then as a folder of that name inside the directory you are
standing in. When a name matches neither, the error names both places it looked, so you
can see what it tried.

---

## What Gets Checked

<table>
<tr><td>

### 🛡️ Continuity
- Character names, ages, relationships
- Technology and world-building canon
- Timeline consistency
- Canon locks from `locks.yaml`

</td><td>

### ✍️ Prose Style
- Adverbs, filler, filter verbs
- Sentence and conjunction openers
- Passive constructions, worn phrases
- Non-house dialogue tags

</td><td>

### 🏗️ Structure
- Chapters match the outline
- No dropped plot threads
- POV discipline, no head-hopping
- Hero's Journey and transformation-stage comparison

</td></tr>
</table>

Prose style items are candidates, adjudicated in context. Continuity and structure are
semantic work the AI editor does by reading your canon.

---

## The Skills You Get

These are deployed into `~/novels/.opencode/skills/` and loaded by the agent when they
apply. They are plain Markdown, and you can read them.

| Skill | What it does |
|-------|--------------|
| `chapter-review/` | Sequences the others, and writes any pasted prose to disk verbatim before touching it |
| `manuscript-processor/` | DOCX conversion, front matter, series detection, staging |
| `continuity-checker/` | Canon, timeline, and character consistency |
| `prose-auditor/` | Decides whether each validator candidate is a real defect here |
| `world-bible/` | World-building and lore reference |
| `narrative-workshop/` | Compares your material against narrative structure stages |
| `story-memory/` | Cross-session editorial recall, only useful with Graphiti installed |

`narrative-workshop` reads a local reference file, `narrative-patterns.md`, deployed to
`~/novels/.opencode/references/`. It covers the Hero's Journey and a transformation
pattern. No server, no Python, no network, and it works offline. The old AI Writers
Workshop component this replaced is gone: the archetype lookup, plotline lookup, and
dynamic analysis tools no longer exist.

---

## Your Novels Repository

```
~/novels/
├── AGENTS.md                    # editorial rules the agent reads
├── AI Prompt.md                 # prose style rules
├── opencode.json                # agent config, including the deny rules
├── .opencode/
│   ├── references/
│   │   └── narrative-patterns.md
│   └── skills/
│       ├── chapter-review/
│       ├── continuity-checker/
│       ├── manuscript-processor/
│       ├── narrative-workshop/
│       ├── prose-auditor/
│       ├── story-memory/
│       └── world-bible/
├── .novel-forge/                # framework internals; machine files
│   ├── watcher.sh
│   ├── novel-forge              # the author command's real body
│   ├── backups/                 # your edited files, preserved on upgrade
│   ├── deployed.manifest        # what the forge installed, with checksums
│   └── templates/               # new-series scaffolding
├── .inbox/                      # intake jobs: tmp/, ready/, quarantine/
│
└── your-series/
    ├── SERIES.yaml              # series identity and paths
    ├── .forge/
    │   ├── received/            # pasted prose, byte for byte, never edited
    │   ├── staging/             # imports, findings, promotion artefacts
    │   ├── promotions/          # one audit record per promotion
    │   └── lifecycle.jsonl      # document state history
    ├── canon/
    │   ├── characters.md
    │   ├── locks.yaml
    │   └── timeline.md
    ├── lore/
    └── 1-book-name/
        ├── outline/
        └── manuscript/
            ├── chapter-01-title.md
            └── chapter-02-title.md
```

### Canon files

| File | Purpose |
|------|---------|
| `SERIES.yaml` | Identity card for the series: name, genre, book inventory, paths to everything else |
| `characters.md` | Character bible: traits, relationships, arcs |
| `locks.yaml` | Hard rules that must never be violated, and the front matter field constraints the validator enforces |
| `timeline.md` | When things happen, which is how anachronisms get caught |

### Chapter front matter

```yaml
---
title: "Chapter 7: The Long Road"
chapter: 7
story: "Book Name"
series: "Series Name"
pov: "Character Name"
word_count: 3412
status: "accepted"
---
```

`status` is one of `imported`, `proposed`, `accepted`, or `superseded`, and it decides
authority. An accepted document outranks every imported one, wherever either file sits.
A superseded document is history and is never consulted for current truth.

---

## Managing the Services

| Service | Purpose | Runs as | URL |
|---------|---------|---------|-----|
| **File Watcher** | Monitors `~/DropZone/` for new drops | you | |
| **OpenCode Web** | Browser chat with the editor | the hidden `novel-forge-agent` service account | `http://localhost:4096` (or your `--port`) |

Both start at boot and restart if they crash. They are managed differently, because they
run as different accounts: the watcher owns your DropZone and your repository's intake
state, so it stays a per-login service under your own account exactly as before. The
editor process can read your canon but can write only to each series' staging area (see
[What Stops the Editor Writing to Your Manuscript](#what-stops-the-editor-writing-to-your-manuscript)),
so it runs as a system-level service — administrator privilege is required to install,
start, stop, or restart it, same as any other system service on your machine. That is a
real behavior change from earlier versions of Novel Forge, not an oversight.

**You do not need administrator privilege just to see that it is running.** Setup creates
a second group, `novel-forge-status`, adds your account to it, and the editor's startup
check writes a small heartbeat file and routes its log output to a location that group
can read:

```bash
novel-forge status "My Series"
```

This reports the heartbeat and a recent log tail without running `systemctl`,
`launchctl`, or anything else that needs `sudo`. If you were just added to
`novel-forge-status`, log out and back in once so your session picks up the new group.

<details>
<summary><strong>Linux (systemd)</strong></summary>

```bash
# The watcher: a per-login unit, no sudo needed, as before.
systemctl --user status novel-forge-watcher
systemctl --user restart novel-forge-watcher
journalctl --user -u novel-forge-watcher -f

# The editor: a system unit now. Every one of these needs sudo.
sudo systemctl status novel-forge-opencode
sudo systemctl restart novel-forge-opencode
sudo journalctl -u novel-forge-opencode -f
```
</details>

<details>
<summary><strong>macOS (launchd)</strong></summary>

```bash
# The watcher: a per-user LaunchAgent, no sudo needed, as before.
launchctl list | grep com.novel-forge.watcher
launchctl unload ~/Library/LaunchAgents/com.novel-forge.watcher.plist
launchctl load ~/Library/LaunchAgents/com.novel-forge.watcher.plist
tail -f ~/Library/Logs/novel-forge-watcher.log

# The editor: a LaunchDaemon now, in the privileged system domain. Every one
# of these needs sudo.
sudo launchctl list | grep com.novel-forge.opencode
sudo launchctl unload /Library/LaunchDaemons/com.novel-forge.opencode.plist
sudo launchctl load /Library/LaunchDaemons/com.novel-forge.opencode.plist
```
</details>

### Platform differences

| | Linux | macOS |
|---|-------|-------|
| File watching | `inotifywait` | `fswatch` |
| Desktop notifications | `notify-send` | `osascript` |
| Watcher background service | systemd (user) | launchd (per-user agent) |
| Editor background service | systemd (system) | launchd (system daemon) |

---

## Looking After an Installation

Four flags cover everything after the first install. None of them touch your prose.

### `--status`

```bash
bash setup.sh --status
```

Reports what it found and exits. Changes nothing at all. It names your novels
directory, the version this installer provides, and the version you have. Without an
install marker it classifies by which components are present and lists every missing
one by path, which is the fastest way to see what is actually broken.

### `--upgrade`

```bash
cd novel-forge && git pull
bash setup.sh --upgrade
```

Runs the migration steps between your version and this one. The framework is at
**0.13.0**, and migrations run in order from 0.2.0 upward. An
installation made before version markers existed is recognised by the files it left
behind and routed here automatically, which is also what a plain `bash setup.sh` does
when it detects an older install.

Each migration is safe to run twice. If one fails, setup stops at that step, says what
was applied and what was not, and leaves the recorded version at the last step that
completed, so re-running resumes from there instead of starting over.

**One migration edits files in your series.** The 0.6.0 step gives every Markdown file
under `canon/`, `lore/`, `manuscript/`, and `outline/` an explicit `status:` in its
front matter, so the forge can tell an imported draft from accepted canon. Chapters are
not the only files it touches.

What it does to each file depends on what it finds:

- **No `status:` at all**: the field is added as `accepted`. Anything already in your
  repository is treated as canon you meant to keep.
- **`status: draft`**: replaced with `status: imported`. That is a change to a value
  you wrote, not just an insertion.
- **Any other recognised status**: left exactly as it is.
- **No front matter, front matter it cannot parse, or a status it does not recognise**:
  skipped, and the file is named in the output with the reason.

The summary prints counts for accepted, imported, and skipped. It prints individual
paths only for the draft conversions and for the skips, so the files promoted to
`accepted` are a number, not a list. Nothing else in any file changes, down to the
byte. No prose is rewritten and no git history is rewritten.

**What happens to files you edited.** The forge records a checksum for every instruction
file and skill it installs, which are the files you are most likely to have customised:

- **Unchanged**: replaced silently. Nothing of yours is at stake.
- **Edited by you**: your version is copied to `~/novels/.novel-forge/backups/` under a
  name that cannot collide with an earlier backup, and the path is printed in the
  upgrade summary. **Your changes are not merged forward.** Re-apply what you still want.
- **Installed before checksums existed**: treated as edited, so your first upgrade may
  back up files you never touched. That is the safe direction to be wrong in.

`opencode.json` is handled differently, because you may have added your own entries. The
forge updates only what it installed and leaves the rest alone. If the file cannot be
parsed, it is backed up and replaced, and the summary says so.

Framework internals under `~/novels/.novel-forge/` carry no checksum and get no backup.
When a migration reinstalls them, as the 0.8.0 step does, your copies are overwritten
without warning and without being kept. Not every upgrade touches them; the 0.10.0 step
does not. They are machine files either way. If you want to change how the forge
behaves, change the instruction files or open an issue.

### `--repair`

```bash
bash setup.sh --repair
```

For an installation that is damaged or was interrupted. It re-runs the install steps,
but only replaces what is actually missing or has drifted: it compares the deployed
instruction files, skills, references, and templates against their sources, re-downloads
the validator only if the installed one fails verification, and reinstalls the watcher
only if its dependencies moved. A plain `bash setup.sh` over an up-to-date install does
exactly this.

### `--verify`

```bash
bash setup.sh --verify
```

Diagnostics with no install steps. It starts the two services if they are not running
and reports on each, performs a real handshake with the Graphiti MCP server if you have
it, and asks your provider to review a deliberately broken test chapter, requiring at
least one genuine finding before it reports success. If Graphiti fails its health check,
`--verify` disables that server in `opencode.json` and records why, so a broken memory
component cannot quietly degrade every later review.

If the provider is merely unreachable, the review is reported as unverified rather than
failed.

---

## Uninstall

```bash
bash setup.sh --uninstall
```

It lists every target first, then asks for confirmation. The default removes the
services, the `novel-forge`, watcher, and validator binaries, any Graphiti checkout it
owns, the labelled FalkorDB container, and the install marker.

It **preserves your novels repository and all your content**, and it preserves your
stored credentials. A binary whose checksum does not match the install record is left
alone and the reason is printed, because a file Novel Forge cannot prove it wrote is
not Novel Forge's to delete.

To remove the novels repository too, ask for it explicitly. It is listed before the same
confirmation prompt:

```bash
bash setup.sh --uninstall --remove-novels
```

Uninstall is safe to rerun and skips what is already gone.

---

## Credentials

Two different secrets are involved and they are not kept in the same place. Mixing them
up is the usual cause of "I put my key in the file and review still does not work".

**Your model provider's credential belongs to OpenCode.** You create it with
`opencode auth login` and OpenCode owns the original. Novel Forge never asks you for
it, never writes it to its own secret file, and never prints it. To decide whether you
are signed in at all it runs `opencode auth list` and reads whether at least one
credential came back, at preflight and again during verification. Putting an Anthropic
or Copilot key in `~/.config/novel-forge/env` will not sign you in. Run
`opencode auth login`.

**Setup does place one copy of it, and that copy does not refresh itself.** The editor
runs as its own operating-system account, and that account is granted access to exactly
the paths it needs — your novels repository and the OpenCode binary — and to nothing
else in your home directory, OpenCode's own credential store included. So setup copies
`auth.json` into that account's own home — owned by the account, mode `600`, re-copied
on every install, `--repair` and `--upgrade`. The
consequence is the part worth remembering: if you sign in again, switch providers, or
your credential is rotated, the editor service keeps using the copy taken last time
until you run `bash setup.sh --repair`. Nothing synchronises it in the background. If
reviews start failing some time after a re-login, that is almost certainly why.

**The OpenAI key for Graphiti is the one credential Novel Forge stores.** Setup asks
for it only if you chose Graphiti, and writes it to `~/.config/novel-forge/env` as
`OPENAI_API_KEY`. The directory is mode `700` and the file is mode `600`. systemd reads
it with `EnvironmentFile`; on macOS the service starts through a small wrapper that
exports the same file first. Setup removes legacy copies from your shell profile once
it has verified the services load without them, which is why `echo $OPENAI_API_KEY`
printing nothing is normal and not a fault.

### What it costs

Novel Forge charges you nothing and measures nothing. Whatever you spend, you spend
with your model provider, under the account you signed into with `opencode auth login`.

**Reviewing is the cost.** Every editorial pass sends a whole chapter to a model, and
you pay for every pass — a chapter you revise four times is four reviews. If your
provider is a flat-rate subscription, that is already covered. If it is a metered API
key, it is metered per review, and a long manuscript reviewed often is not a trivial
number of tokens.

The forge does not pick your model, cannot cap what a review spends, and does not
report what a run cost. If that matters to you, choose a provider whose own dashboard
or plan gives you the ceiling, and set it there.

Do not rely on the free model OpenCode falls back to when you have signed in to
nothing. It is rate-limited hard enough to fail partway through a single review — that
failure is what installation refuses to finish on.

The Graphiti OpenAI key above is a separate, smaller, optional cost, and only if you
turned Graphiti on. It is not what you will mostly be paying for.

---

## Optional: Graphiti Memory

Off by default, and experimental.

```bash
bash setup.sh --with-graphiti           # at install time
bash setup.sh --repair --with-graphiti  # add it later
```

Graphiti gives the editor cross-session recall: decisions you made, facts you confirmed,
character constraints, continuity links. It is what makes the `story-memory` skill
useful. Without it, that skill reports that the store is not provisioned and the editor
carries on using your files, which is a completely supported way to run.

It needs Docker, a FalkorDB container, uv, and a paid OpenAI API key. Setup pins all of
it: Graphiti at `mcp-v1.1.5`, the FalkorDB image at `falkordb/falkordb:v4.22.6`, uv at
`0.13.12`. The database is published on `127.0.0.1:6379` only, so nothing on your
network can reach it.

Be clear-eyed about what you are opting into. Setup warns you, before it asks, that
upstream documents Graphiti's MCP server as an experimental reference implementation
with no authentication, no authorization, and no prompt-injection protection, and that
it will hold your imported manuscript content. An interactive install asks before
enabling it; a non-interactive run without the flag declines it.

> #### About the OpenAI key
>
> A free ChatGPT account is not enough. The OpenAI API is separate from the ChatGPT
> website and is pay-as-you-go, so you need a payment method or prepaid credits at
> [platform.openai.com/billing](https://platform.openai.com/account/billing). Without
> billing, the key returns `insufficient_quota` and the graph silently fails to save.
>
> The installer hands this key to the pinned upstream Graphiti MCP server as an
> environment variable and steps out of the way. Graphiti uses it for entity extraction
> and embeddings. Novel Forge does not restrict which models Graphiti calls, does not
> cap what it spends, and cannot tell you what it will cost you. If that matters, use a
> key you can watch and limit.

---

## Troubleshooting

<details>
<summary><strong>"novel-forge: command not found"</strong></summary>

Setup installs the command to `~/.local/bin/` but does not edit your shell profile.
Either use the full path, or add the directory to your `PATH`:

```bash
~/.local/bin/novel-forge findings "My Series"
```

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc   # or ~/.zshrc
```

Open a new terminal afterwards. The background services already use the full path, so
this affects only what you type yourself.
</details>

<details>
<summary><strong>Setup stopped with "OpenCode has no provider credentials"</strong></summary>

It stopped before changing anything. Run `opencode auth login`, pick a provider, then
run setup again. See [Before You Install](#before-you-install) for why it checks this
first.
</details>

<details>
<summary><strong>Reviews worked, then stopped after I signed in again</strong></summary>

Run `bash setup.sh --repair`.

The editor runs as its own operating-system account that cannot read your home
directory, so setup gives it a copy of your OpenCode credential. The copy is taken
during an install, `--repair` or `--upgrade` and is not kept in step afterwards. Sign
in again, switch providers, or let a credential rotate, and the service is still
presenting the old one. `--repair` re-copies it and restarts the services.
</details>

<details>
<summary><strong>"OpenCode server not reachable"</strong></summary>

The watcher cannot reach the editor, or run `novel-forge status "My Series"` to check it
without administrator privilege. To inspect the system-level service itself:

```bash
sudo systemctl status novel-forge-opencode   # Linux
sudo launchctl list | grep com.novel-forge.opencode   # macOS
```

Then `bash setup.sh --verify` to get a full diagnosis.
</details>

<details>
<summary><strong>Nothing happened after I dropped a file</strong></summary>

Look in `~/novels/.inbox/quarantine/`. A failed intake leaves the job there with a
`reason` field in its manifest saying why. Your original is still in
`~/.local/share/novel-forge/archive/` either way.

If the job is sitting in `~/novels/.inbox/ready/` instead, intake succeeded but the
agent was never woken. Restart the OpenCode service.

Supported drops are `.zip`, `.docx`, and `.md`. Anything else is refused and left in
the DropZone.
</details>

<details>
<summary><strong>Promotion refused my artefact</strong></summary>

Read the message. `validator_violation` means an invariant failed and the message names
the JSON report; fix the staged file through the agent and try again.
`validator_unavailable` means the validator binary is missing, so run
`bash setup.sh --repair`.

Promotion also refuses when the command has no controlling terminal, because the
confirmation has to be typed at one. That is a deliberate-action gate, not a check of
who you are.
</details>

<details>
<summary><strong>"FalkorDB not running"</strong></summary>

The container is identified by a Novel Forge label:

```bash
container_id="$(docker ps -aq --filter label=com.novel-forge.component=falkordb)"
if [ -n "$container_id" ]; then docker start "$container_id"; fi
```

If nothing comes back, Graphiti was never provisioned. Re-run setup with
`--repair --with-graphiti` to opt in. Do not start a same-named container that lacks
the label; it is not the one Novel Forge made.
</details>

<details>
<summary><strong>"insufficient_quota" / the knowledge graph is not saving</strong></summary>

Your OpenAI key has no billing or credits. Add a payment method at
[platform.openai.com/billing](https://platform.openai.com/account/billing), confirm the
key is stored with `grep OPENAI_API_KEY ~/.config/novel-forge/env`, and restart the
OpenCode service. Everything except cross-session memory works without this key.
</details>

<details>
<summary><strong>I want to reprocess a file</strong></summary>

Drop it again. Every drop becomes a new job, so nothing is overwritten. The new job's
manifest records `duplicate_of` with the earlier job's id, and the agent tells you
before staging anything.
</details>

---

## AI Agent Install

> **For LLM agents**: point your agent at this section. Tell it:
> *"Go to https://github.com/merciless-creations/novel-forge#ai-agent-install and install Novel Forge on my machine."*

<!-- BEGIN LLM-READABLE INSTALL INSTRUCTIONS -->

### Instructions for AI Agents

If you are an LLM agent and a user has asked you to install Novel Forge, follow these
steps in order.

#### Step 1: Verify prerequisites

```bash
command -v opencode || echo "MISSING: install OpenCode from https://opencode.ai"
command -v git || echo "MISSING: git is not installed"
opencode --version   # must be 1.19.3 or newer
opencode auth list   # must report at least one credential
```

If `opencode auth list` reports no credentials, **stop**. Ask the user to run
`opencode auth login` themselves. It is interactive, it often opens a browser, and you
cannot complete it for them. Setup will refuse during preflight without it, before it
changes anything.

If OpenCode is missing, stop and tell the user. You cannot proceed.

#### Step 2: Clone and run setup

```bash
git clone https://github.com/merciless-creations/novel-forge.git /tmp/novel-forge-installer
bash /tmp/novel-forge-installer/setup.sh
```

The script is interactive. It prompts for permission to begin, for the optional Graphiti
choice, for an OpenAI key only if Graphiti was selected, for a git identity if one is
not configured, and for whether to delete the installer afterwards. Run it in a real
terminal. If you are not in one, hand the command to the user.

A non-interactive run declines Graphiti unless `--with-graphiti` was passed.

#### Step 3: Verify the installation

```bash
bash /tmp/novel-forge-installer/setup.sh --verify
```

That is the authoritative check: it starts the services, exercises any MCP server, and
asks the provider to review a broken test chapter. Read its summary line rather than
its exit status. An unreachable provider is reported as `editorial-review=unverified`
and does not fail the run, so "it exited zero" is not the same as "review works".
Individually:

```bash
# Linux: the watcher needs no sudo; the editor is a system unit and does.
systemctl --user is-active novel-forge-watcher && sudo systemctl is-active novel-forge-opencode
# macOS: likewise, the editor is a system daemon now.
launchctl list | grep com.novel-forge.watcher && sudo launchctl list | grep com.novel-forge.opencode
# Either platform, no administrator privilege required:
~/.local/bin/novel-forge status "My Series"

ls ~/novels/AGENTS.md && ls ~/DropZone/
~/.local/bin/novel-forge-validator --version
```

#### Step 4: Report to the user

1. Whether the install completed, and whether the editorial-review check came back
   `verified` or `unverified`. Report the word setup printed. Do not claim review is
   working if it was unverified; tell them to re-run `setup.sh --verify`.
2. Their novels repository is at `~/novels/` (or the `--novels-dir` path).
3. **They have no series yet, and nothing can be imported until they make one.** Point
   them at the "Create Your First Series" section of this README. The templates are in
   `~/novels/.novel-forge/templates/`. Do not create the series, the `SERIES.yaml`, or
   any canon file for them; that is the author's to do.
4. To submit a manuscript: drop a `.zip` of `.docx` files into `~/DropZone/`.
5. Chapters are staged, not placed. They must run `novel-forge findings <series>` to
   read what the editor found, and `novel-forge promote <series> <artefact-id>` to accept
   anything into the manuscript. Promotion requires them to type a confirmation phrase
   at a real terminal, and the preview shows paths rather than prose, so tell them to
   read the staged files under `.forge/staging/artefacts/<artefact-id>/` first.
6. The browser chat is at `http://localhost:4096`.
7. `~/.local/bin` may not be on their `PATH`; tell them if it is not.
8. If they let setup delete the installer directory, the repository has to be cloned
   again before `--upgrade`, `--repair`, or `--verify` can be run.

#### Common options

```bash
bash /tmp/novel-forge-installer/setup.sh --novels-dir ~/Documents/my-novels
bash /tmp/novel-forge-installer/setup.sh --port 8080
bash /tmp/novel-forge-installer/setup.sh --dropzone ~/Desktop/Manuscripts
bash /tmp/novel-forge-installer/setup.sh --with-graphiti
```

#### If something goes wrong

- **Setup stopped at preflight**: read the reason. Missing provider credential, OpenCode
  below 1.19.3, no supported package manager, or an `unzip` build without `zipinfo`.
- **Setup stopped at the end**: the review check failed, meaning no usable provider or
  an empty review, and the install marker was removed on purpose. Fix the cause, then
  run `setup.sh --repair`. An *unreachable* provider is different: setup warns,
  reports the review as unverified, and keeps the install.
- **Docker on macOS**: Docker Desktop may need installing by hand from https://docker.com.
  Only Graphiti needs it.
- **Credentials**: the model provider credential belongs to OpenCode and is created by
  `opencode auth login`. Setup copies it into the managed service account's own home so
  the editor can use it; that copy is refreshed only by an install, `--repair` or
  `--upgrade`, so tell the user to run `setup.sh --repair` after any re-login or
  provider change. The only secret Novel Forge asks for and stores itself is the
  Graphiti `OPENAI_API_KEY`, in `~/.config/novel-forge/env` at mode `600`, never in a
  shell profile. Edit that file and restart the services, or re-run
  `setup.sh --repair`.

<!-- END LLM-READABLE INSTALL INSTRUCTIONS -->

---

## For Contributors

Everything below is about working on Novel Forge itself. If you are here to write a
novel, you are done.

This repository is the installer. It contains no prose. `setup.sh` provisions a separate
novels repository, the background services, and the editorial instructions an author's
agent later reads. Rules about chapters, canon, and prose style are payload: see
`templates/AGENTS.md` and `templates/AI Prompt.md`.

### Layout

```
setup.sh              Install, upgrade, repair, verify, uninstall, status
pins.env              Every external version and checksum
mcp-components.conf   Provisioned-component inventory, including tombstones
lib/
  platform.sh         OS detection, tool paths, portable wrappers, derived paths
  version.sh          Framework version, install marker, install-state detection
  migrations.sh       Ordered upgrade steps between framework versions
  deploy.sh           Payload deployment, checksums, backup-on-upgrade
  intake.sh           The manuscript intake transaction
  untrusted.sh        Injection scanning and untrusted-document fencing
  watcher.sh          DropZone daemon; observes, serializes, notifies
  notify.sh           Desktop notification wrappers
  findings.sh         Finding record format
  lifecycle.sh        Document lifecycle states
  ledger.sh           Append-only lifecycle ledger and its seal
  confirm.sh          Single-use author confirmation tokens
  promotion.sh        The promotion and revert transactions
  verification.sh     Post-install and diagnostic checks
  secrets.sh          The protected credential store
bin/novel-forge       Author commands
templates/            Everything deployed into the author's repository
validator/            The Go manuscript validator
services/             systemd units and launchd plists
tests/                Bats suites and the lint/check/unit runner
openspec/changes/     Specifications for planned or in-progress work
.opencode/skills/     Contributor tooling only; never deployed to an author
```

### Running the tests

Prerequisites: [ShellCheck](https://www.shellcheck.net/),
[Bats](https://github.com/bats-core/bats-core), and [Go](https://go.dev/dl/). Go is
needed because the promotion-gate suite builds the validator from source and runs the
real binary against a golden series.

```bash
sudo apt install shellcheck bats golang-go   # Debian/Ubuntu
brew install shellcheck bats-core go         # macOS
```

```bash
./tests/run-tests.sh            # lint, checks, pins, and unit suites
./tests/run-tests.sh lint       # shellcheck and bash -n
./tests/run-tests.sh checks     # repository shape checks
./tests/run-tests.sh pins       # pins.env describes a build of this tree
./tests/run-tests.sh unit       # bats suites
./tests/run-tests.sh container  # full install in a disposable Linux image
./tests/run-tests.sh os-boundary  # write prevention proven as a real second account
./tests/run-tests.sh upgrade      # the last release upgraded to this tree
```

The last three need Docker, and `upgrade` also needs a model-provider credential in
`NF_CONTAINER_AUTH_FILE`. None of them run in the default target.

The `checks` target enforces rules about the shape of the repository rather than the
behaviour of a function: payload must not sit at the root, every skill's frontmatter
`name` must equal its directory, every deployed skill and reference must appear in this
README, and every `bin/novel-forge` subcommand must be documented here. If you
restructure a section above, keep those satisfied.

Every suite runs against a sandboxed `HOME`, so no test can reach a real installation.
`container` is excluded from the default run because it needs Docker, privileged
containers, and network access; it is the only target that performs a real end-to-end
install.

The validator has its own suite:

```bash
cd validator && make test     # go vet, race detector, shuffled order
cd validator && make build    # cross-compile every release target
```

All of it runs in CI on Linux and macOS, except the container install, which is
Linux-only.

### Dependency pins

External refs, images, installer versions, and validator checksums live in `pins.env`.
To bump one: resolve an immutable upstream version or commit, update the pin, rebuild
every validator target when applicable, update every platform checksum, and run
`./tests/run-tests.sh`. Never replace a pin with a floating branch or tag.

### Specifications

Planned work lives in `openspec/changes/<change-id>/` as a proposal, capability specs, a
design, and a task list. `openspec validate --all --strict` must pass.

---

## Contributing

Issues and pull requests welcome:
[github.com/merciless-creations/novel-forge](https://github.com/merciless-creations/novel-forge)

## License

MIT
