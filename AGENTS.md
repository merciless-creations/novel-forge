# Novel Forge — Framework Repository

This repository is the **installer** for Novel Forge. It is not a manuscript repository and contains no prose.

Running `setup.sh` provisions a separate novels repository (`~/novels` by default), background services, and the editorial instructions an author's agent later reads. If you are looking for the rules about chapters, canon, and prose style, they are payload: see `templates/AGENTS.md` and `templates/AI Prompt.md`. Those files describe the behaviour of an agent working in an author's repository and do not apply to work done here.

## Layout

```
setup.sh              Install, upgrade, repair, and status entry point
lib/
  platform.sh         OS detection, tool paths, portable wrappers, derived paths
  version.sh          Framework version, install marker, install-state detection
  migrations.sh       Ordered upgrade steps between framework versions
  intake.sh           The manuscript intake transaction
  watcher.sh          DropZone daemon; observes, serializes, notifies
  notify.sh           Desktop notification wrappers
templates/            Everything deployed into the author's repository
  AGENTS.md           Editorial instructions (payload)
  AI Prompt.md        Prose style rules (payload)
  skills/             The editorial skills deployed to the author
  *.tmpl              New-series scaffolding
services/             systemd units and launchd plists
tests/                Bats suites and the lint/unit runner
openspec/changes/     Specifications for work that is planned or in progress
.opencode/skills/     Contributor tooling only; never deployed to an author
```

## Working here

Run `./tests/run-tests.sh` before proposing a change. The default target runs ShellCheck and `bash -n` over every shell source, then the repository checks, then the pin check, then every Bats suite; each is also available alone as `lint`, `checks`, `pins`, and `unit`. Three further targets need Docker and are excluded from the default: `container` installs the framework end to end in a disposable image, `os-boundary` runs the write-prevention battery as a real second account, and `upgrade` installs the last released version and upgrades it to this tree.

CI runs `unit` on Linux and macOS, and `lint`, `checks`, `container`, and `os-boundary` on Linux alone. It never runs `upgrade`, which needs a model-provider credential in `NF_CONTAINER_AUTH_FILE`, so the upgrade path is proven only when someone runs it by hand. A green CI run says nothing about the macOS half of any target but `unit`.

The `checks` target enforces rules about the shape of the repository rather than the behaviour of a function. It is where a claim in the documentation gets pinned to the code behind it: that payload does not sit at the root, that every skill's frontmatter `name` equals its directory, that every deployed skill and reference appears in the README, that the README states the framework version this tree ships. When you find a documented claim that has drifted from the code, fix the claim and add the check that would have caught it.

Every suite runs against a sandboxed `HOME`. No test may touch a real installation.

## Conventions

**Bash 3.2 is the floor.** macOS ships bash 3.2.57 and that is what the installed watcher runs under. No associative arrays, no `mapfile`, no `${var^^}`, and never `"${arr[@]}"` on a possibly-empty array without the `${arr[@]+...}` guard.

**Libraries are sourced, not executed.** They do not set `-euo pipefail`; the calling script owns error handling. A library that must run standalone guards its entry point with `[[ "${BASH_SOURCE[0]}" == "${0}" ]]`.

**Portability belongs in `lib/platform.sh`.** `sed_i`, `nf_sha256`, `nf_file_size`, `nf_run_with_timeout` exist because GNU and BSD disagree. Reach for the wrapper rather than the GNU spelling: there is no `timeout`, no `readlink -f`, and no `stat -c` on a stock Mac.

**Never report success you did not verify.** `|| true` on an install step, `2>/dev/null` over an error, and an unconditional `log_ok` after a command that may have failed are the pattern this project is actively removing.

**Never destroy author content.** Nothing under the author's repository is deleted by the framework. Intake moves files rather than copying and deleting, archives the original before opening it, and leaves failed work in quarantine. Any recursive removal must be provably confined to a directory this process created.

**Pin what you fetch.** External repositories, images, and packages are pinned to an exact version.

## Specifications

Planned work lives in `openspec/changes/<change-id>/` as a proposal, capability specs, a design, and a task list. `openspec validate --all --strict` must pass. Check a task off only when it is done, and when leaving one unchecked, append the reason to its line.
