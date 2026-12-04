# Harden Installer

## Why

`setup.sh` reports success it did not achieve. The Graphiti dependency install is written as `uv pip install … 2>/dev/null || uv sync … 2>/dev/null || true`, immediately followed by `log_ok "Graphiti Memory MCP installed"`. The Mem0 step has the same shape. Both branches can fail, both error streams are discarded, and the trailing `|| true` guarantees the script continues to a green checkmark. A user whose install failed completely is told it succeeded, and discovers otherwise only when an editorial session silently cannot reach its tools.

The same optimism runs through the rest of the script. Nothing verifies that OpenCode has a working model provider, so a clean install can finish, print its success banner, and be structurally incapable of reviewing a chapter — the single thing the product exists to do. Nothing verifies that any MCP server actually starts. Dependencies are fetched from moving targets: two `git clone` invocations with no tag or commit, a Docker image on `:latest`, and unpinned Python packages, so an install that worked yesterday can break today with no change on the user's side.

Secret handling is the sharpest remaining edge. Keys are appended to `~/.bashrc` or `~/.zshrc` in plaintext with no grep-before-append, so re-running setup accumulates duplicate `export` lines. A `chmod 600` env file at `~/.config/novel-forge/env` already exists and is the obviously correct home for these values, but only the systemd unit reads it; the macOS launchd plist sources `.zshrc` and has no reference to the env file at all. Removing the shell-rc write without first fixing the plist would leave every macOS installation with no keys, which makes the ordering of this change load-bearing rather than incidental.

There is also no way out. The installer has no uninstall, no upgrade path, no version marker, and no rollback, so every re-run is a fresh install over the top of whatever was already there.

## What Changes

**BREAKING**: Setup fails on error instead of continuing. Installs that previously reported success while partially broken will now stop and report the failure.

- Remove every `|| true` that masks a failing install step, and make each step's success claim conditional on verified evidence.
- Add preflight verification of required tools with minimum versions, failing before any mutation occurs.
- Pin every external dependency: git clones to tags or commits, container images to digests, Python packages to versions.
- Add post-install health checks that start each provisioned MCP server and confirm it responds.
- Verify an editorial review can actually run by exercising the configured model provider end to end.
- Make `~/.config/novel-forge/env` the single source of secrets, teach the launchd plist to read it, and only then remove the shell-rc write.
- Make secret writes idempotent and ensure secrets never reach logs, transcripts, or git.
- Add an install version marker, an idempotent re-run path, an upgrade path, and an uninstall.
- Correct the stale port references in `README.md` at lines 160, 262, and 472; the installer already substitutes the selected port into every service unit.

## Capabilities

### New Capabilities

- `install-verification`: Fail-fast installation with verified preflight, pinned dependencies, post-install health checks, version marking, idempotent re-run, upgrade, and uninstall.
- `secret-management`: A single protected secret store read identically by every supported service manager, written idempotently and never exposed in logs or version control.

## Impact

- **Affected specs**: `install-verification` (new), `secret-management` (new).
- **Affected code**: `setup.sh` (`preflight`, `install_system_deps`, `install_docker_falkordb`, `install_uv`, `install_mcp_servers`, `configure_api_keys`, `generate_env_file`, `install_services`, `finish`); `lib/platform.sh` (version detection helpers); `services/com.novel-forge.opencode.plist` and `services/com.novel-forge.watcher.plist` (env file loading); `services/novel-forge-opencode.service` and `services/novel-forge-watcher.service`; `README.md` (stale port references, install prerequisites).
- **Affected users**: Existing installs carry duplicate `export` lines in their shell rc from prior runs; upgrade removes them. macOS users must be migrated to the env file before the rc write is withdrawn, so the two steps ship in a fixed order.
- **Risk**: Medium. Failing fast surfaces pre-existing breakage that was previously invisible, which will look like a regression to users whose installs were quietly incomplete.
