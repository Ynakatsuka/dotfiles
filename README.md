# dotfiles

Personal dotfiles managed with `chezmoi`.

This repository bootstraps a working shell and development environment for macOS and Ubuntu, with a bias toward fast terminal workflows and reproducible machine setup.

## What This Repo Manages

- Shell environment: `zsh`, `bash`, aliases, FZF helpers
- Git workflow: aliases, worktree helpers
- Terminal tools: `tmux`, `mise`, `direnv`, CLI setup
- Desktop automation: Hammerspoon window layouts
- AI tooling: Claude Code / Codex / Antigravity CLI related config
- Secrets with encryption: SSH and gcloud config via `age`

## Repository Layout

`.chezmoiroot` points chezmoi at `home/`, so only files under `home/` deploy to `$HOME`:

| Path | Purpose |
|------|---------|
| `home/` | Chezmoi source state (deployed to `$HOME`) |
| `bootstrap/` | Machine setup scripts (repo-only) |
| `scripts/` | Repo maintenance utilities (repo-only) |
| `tests/` | Repository test suite (repo-only) |

## Quick Start

OS (macOS / Linux) is auto-detected. Choose a plan:

```bash
make -C bootstrap full      # Everything: system packages, apps, CLIs, dotfiles, mise tools
make -C bootstrap standard  # CLIs + dotfiles + mise tools (no sudo on Linux)
make -C bootstrap minimal   # Dotfiles only (chezmoi apply)
make -C bootstrap verify    # Verify chezmoi and mise bootstrap convergence
```

### One-Liner Install

Fastest path for a user-local Linux setup. Requires `curl`, `git`, and `make`:

```bash
DOTFILES_SOURCE="$HOME/ghq/github.com/Ynakatsuka/dotfiles" && \
  { [ -d "$DOTFILES_SOURCE" ] || git clone https://github.com/Ynakatsuka/dotfiles.git "$DOTFILES_SOURCE"; } && \
  make -C "$DOTFILES_SOURCE/bootstrap" standard
```

Detailed bootstrap behavior lives in [bootstrap/README.md](bootstrap/README.md).

## Common Tasks

### Bootstrap Plans

| Command | Purpose |
|---------|---------|
| `make -C bootstrap full` | Full bootstrap (system packages + apps + CLIs + dotfiles + age + mise) |
| `make -C bootstrap standard` | CLIs + dotfiles + mise (no sudo on Linux except the optional Tailscale install; mise installs age after the first apply) |
| `make -C bootstrap minimal` | Dotfiles only (chezmoi apply) |
| `make -C bootstrap verify` | Verify the full declared chezmoi and mise bootstrap state |

### Maintenance

`mise run maintenance` pulls the dotfiles source, applies it with `--force`,
and verifies the managed target state before updating tools, Homebrew
packages, and Claude Code, then runs `git-sync-base-branches` for every ghq
repository. In an interactive zsh, a successful run then restarts the shell. Managed target
changes and files listed in `home/.chezmoiremove` are overwritten or removed
during apply; unmanaged files are outside this cleanup.

`mise run maintenance --skip-casks` leaves Homebrew casks alone, because their
upgrades can quit running apps or ask for an administrator password. On macOS,
the `com.dotfiles.maintenance` LaunchAgent runs it every day at 03:30, or once
after waking if the Mac was asleep, so casks are upgraded only by a manual
`mise run maintenance`. The first failing step stops the run. Each run appends
a `START` line, the output, and an `END exit=<code>` line to
`~/Library/Logs/maintenance.log`; a `START` without an `END` means the run was
killed.

### Tests

Run every repository test from one command, or list and select cases by name:

```bash
bash tests/test.sh
bash tests/test.sh --list
bash tests/test.sh test-delegation my-japanese-editor
```

The runner covers `tests/test-*.sh`, `tests/test-*.zsh`, and the Python unit tests of the `my-better` and Japanese editor skills. It checks required tools before running selected cases and reports all failures at the end. `test-prune-old-worktrees` uses GNU `date` and `touch`, so the full suite reports it as skipped on macOS; selecting it there is an error. CI runs the full suite on Linux.

### Shell Startup Time

Print the average interactive zsh startup time over N runs (default 10):

```bash
zsh scripts/zsh-startup-time.zsh 10
```

### Reload Config

```bash
source ~/.zshrc
tmux source ~/.tmux.conf
```

For a forced re-init:

```bash
chezmoi -S "$HOME/ghq/github.com/Ynakatsuka/dotfiles" init --apply https://github.com/Ynakatsuka/dotfiles.git --force
```

### Agent Instructions

Agent instructions are layered by scope. Root files describe only this repository. Files under `home/` are deployed globally and therefore must not contain dotfiles- or chezmoi-specific rules:

| Source | Scope / Destination |
|--------|---------------------|
| `AGENTS.md` | This repository, shared across compatible agents |
| `CLAUDE.md` | This repository, imports `AGENTS.md` for Claude Code |
| `home/AGENTS.md` | Global shared rules → `~/AGENTS.md` |
| `home/dot_claude/CLAUDE.md.tmpl` | Global Claude additions → `~/.claude/CLAUDE.md` |
| `home/dot_codex/AGENTS.md.tmpl` | Global Codex additions → `~/.codex/AGENTS.md` |
| `home/dot_gemini/GEMINI.md.tmpl` | Global Antigravity CLI (`agy`) rules → `~/.gemini/GEMINI.md` |

Run these checks after changing agent instructions or shell tool management:

```bash
mise run check-agent-environment
bash tests/test-rtk-rewrite-hook.sh
bash tests/test-delegation.sh
codex exec --ephemeral --sandbox read-only -c 'approval_policy="never"' \
  "Summarize the current instructions and list their source files. Do not modify files."
```

For interactive clients, use `/memory` in Claude Code to inspect the loaded instruction context. Restart an active session after changing persistent instructions.

### Codex Subagent Policy

`home/dot_codex/private_config.toml.tmpl` is the sole managed source for
Codex subagent defaults. Its standard `[agents]` section is deployed to
`~/.codex/config.toml` by:

```bash
chezmoi apply
```

The config template preserves Codex-managed desktop preferences, hook trust
state, the ChatGPT app's `notify`, `marketplaces`, `plugins`, and `mcp_servers`
entries, and project entries whose paths do not exactly match the home directory
or a ghq repository root. Those exact paths remain trusted by the dotfiles
policy; existing entries for subdirectories are preserved while their paths
exist. Entries for paths that no longer exist, such as removed worktrees, are
dropped when the template renders. `cdx` trusts its project and Git root for
each run through `-c projects={...}` instead of writing them to `config.toml`.
Run `bash tests/test-codex-config.sh` to verify config preservation and
idempotence, and `bash tests/test-codex-cdx-trust.sh` to verify `cdx` trust.

The Browser service registration belongs to the ChatGPT app, not to a pinned
dotfiles version. Before preserving an enabled `node_repl` registration, the
template checks that its absolute `browser` service path names an existing
file. A missing file stops rendering, including `chezmoi diff` and `apply`,
with a repair message instead of copying the stale registration forward.
Other trusted services and MCP servers remain unchanged. Module specifiers
and file URLs are resolved by the runtime and are not checked by this guard.

The ChatGPT app copies its bundled plugins into `~/.codex/plugins/cache/` only
at startup. If that copy fails, the app can still register the new version's
path. To repair it:

1. Quit ChatGPT and relaunch it from the Dock or Finder, or run
   `env -u CODEX_HOME open -a ChatGPT`. `open` passes the shell environment to
   the app, so a terminal `CODEX_HOME` would make the app start with that Codex
   home instead of `~/.codex`.
2. Confirm that the registered service path now exists. If it is still
   missing, stop and report the registration and plugin versions through
   `/feedback`; do not guess a replacement path.
3. Run `chezmoi diff ~/.codex/config.toml` and inspect the change before a
   targeted `chezmoi apply ~/.codex/config.toml`.

Do not delete `node_repl` or its other service registrations, broaden trusted
code paths, select the newest cache directory, or create a `latest` symlink.
This guard detects missing files; it does not prove that existing client and
service versions are compatible or change the app's trusted executable.

Personal skills are managed under `~/.claude/skills/` and linked into
`~/.agents/skills/` for Codex; no duplicates are generated under `~/.codex/skills/`.

CCV (Claude Code Viewer) runs only on Linux hosts, so `~/.config/ccv-preview/`, `prune-old-worktrees`, and the CCV status line proxy
deploy only there. `~/.claude/scripts/statusline.sh` routes the Claude Code
status line through that proxy on Linux and runs `ccusage` directly elsewhere.

### OS Boundary, UAT Separation, and Host Cleanup

`codex-task` enforces the macOS/Linux boundary with `uname -s`: `--use computer-use` and `--use chrome` exit immediately with status `2` on non-macOS hosts and direct Linux workflows to headless browser CLIs (`agent-browser` / `playwright-cli`) or the Homeport shared browser. On Linux, `chezmoi` omits (and removes) the macOS-only `chrome.md` and `computer-use.md` playbooks, branches `CLAUDE.md` / Codex `AGENTS.md` / `slack.md` by OS, and `home/.chezmoitemplates/claude-settings.json` denies `mcp__slack__*` and `mcp__claude_ai_Slack__*`. UAT accounts are kept separate from agent subscription accounts: standard UAT defaults to a clean headless browser with a dedicated test account (via `op` CLI or test config), and only SSO/passkey-required UAT uses the macOS Chrome InsightX work profile or a dedicated UAT profile.

Managed templates (`home/.chezmoitemplates/claude-settings.json`, `home/dot_codex/private_config.toml.tmpl`) do not define Claude Slack MCP servers or hardcoded Codex `node_repl` entries. `mise run check-agent-environment` (`dotfiles-agent-env-check`) automatically fails and prints remediation commands if a user-scope `slack` entry reappears in `~/.claude.json` or duplicate `node_repl` entries appear in `~/.codex/config.toml`. Clean up unmanaged host-local duplicates once per machine:

#### macOS one-shot verification and cleanup

1. Inspect `~/.codex/config.toml` for duplicate `node_repl` tables before applying dotfiles (keep the active ChatGPT-owned registration; remove only duplicate blocks after backing up):

   ```bash
   rg -n '^\[mcp_servers(\."?node_repl"?|\b)|node_repl' ~/.codex/config.toml
   cp -n ~/.codex/config.toml "$HOME/.codex/config.toml.bak.$(date +%Y%m%d-%H%M%S)"
   # If duplicate [mcp_servers.node_repl] blocks exist, edit ~/.codex/config.toml to keep one valid entry, then verify (Python 3.11+):
   python3 -c 'import pathlib, tomllib; tomllib.loads(pathlib.Path.home().joinpath(".codex/config.toml").read_text()); print("TOML OK")'
   ```

2. Apply dotfiles and run the local environment checks in one pass:

   ```bash
   chezmoi git pull -- --ff-only && chezmoi diff && chezmoi apply -v
   if [ -f ~/.claude.json ]; then
     jq '.mcpServers // {} | keys' ~/.claude.json
   else
     echo "~/.claude.json not found"
   fi
   # If "slack" appears in ~/.claude.json, remove it:
   # claude mcp remove -s user slack

   # Chrome profiles and NativeMessagingHosts (confirm 1-to-1 InsightX work / dedicated UAT profile mapping)
   jq -r '.profile.info_cache | to_entries[] | "\(.key)\t\(.value.name)\t\(.value.user_name // "-")"' \
     "$HOME/Library/Application Support/Google/Chrome/Local State"
   ls -la "$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts" \
     "/Library/Google/Chrome/NativeMessagingHosts" 2>/dev/null || true

   # Non-interactive 1Password CLI check
   op --version && op whoami --format json | jq '{email, url, account_uuid}'
   op item list --categories Login --format json | jq 'length'

   # Open macOS Accessibility & Screen Recording settings to verify ChatGPT / Codex permissions
   open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
   open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
   ```

   In Chrome, verify that the Codex/ChatGPT extension and Native Messaging host target only the InsightX work profile or a dedicated UAT profile (1-to-1), without mixing personal profiles.

#### Linux local duplicate Slack MCP cleanup

Claude Code's runtime `~/.claude.json` is outside dotfiles management. Remove any user-scope `slack` MCP entry on Linux:

```bash
jq '.mcpServers // {} | keys' ~/.claude.json
claude mcp remove -s user slack
jq '.mcpServers // {} | keys' ~/.claude.json
```

### RTK Command Rewriting

RTK reduces token-heavy shell output. Codex is instructed to invoke it directly, while Claude Code uses the Bash `PreToolUse` hooks in `home/.chezmoitemplates/claude-settings.json`:

- `bulk-read-guard` denies unbounded reads of text files over 350 lines (see Model Delegation).
- `rtk-rewrite.sh` delegates supported commands to `rtk rewrite`, then calls `ensure-mise-path.sh` to put mise-managed tools on `PATH`, whether or not RTK rewrote the command.

Claude Code runs these hooks in parallel and keeps only one rewritten command, so `ensure-mise-path.sh` is not registered separately.

In plan mode, `rtk-rewrite.sh` leaves commands unchanged, because rewritten read-only commands would require approval.

Run `bash tests/test-rtk-rewrite-hook.sh` after changing RTK, either script, or the registered Bash hooks.

### Skill locations

| Scope | Source and discovery |
|---|---|
| Shared | `home/dot_claude/skills/` deploys to `~/.claude/skills/`. A chezmoi script links those skills into `~/.agents/skills/` for Codex and Antigravity CLI. |
| This repository | `my-update-models` and `my-skill-creator` live in `.agents/skills/`. The entries in `.claude/skills/` point to the same files. Both directories are outside the chezmoi source root. |
| Homeport orchestrator | When `~/.claude-code-viewer/custom-agents/workspaces/orchestrator/` already exists, chezmoi installs `my-decision-note` in `.agents/skills/` inside that workspace and links it from the workspace's `.claude/skills/`. Homeport owns the workspace settings and hooks. |

Shared writing resources live under `~/.local/share/homeport-writing/` on
every host. The orchestrator's skill uses those resources.

When migrating a host with Homeport, update the chezmoi source and apply the shared
resources and the two workspace entries before the full apply removes the old global
skill:

```bash
workspace="$HOME/.claude-code-viewer/custom-agents/workspaces/orchestrator"
chezmoi diff "$HOME/.local/share/homeport-writing" \
  "$workspace/.agents/skills/my-decision-note" "$workspace/.claude/skills/my-decision-note"
chezmoi apply --parent-dirs "$HOME/.local/share/homeport-writing" \
  "$workspace/.agents/skills/my-decision-note" "$workspace/.claude/skills/my-decision-note"
test -f "$workspace/.agents/skills/my-decision-note/SKILL.md" &&
  test -f "$workspace/.claude/skills/my-decision-note/SKILL.md"
```

After both checks pass, inspect `chezmoi diff` and run the full `chezmoi apply`.
Start a new session in the orchestrator workspace to pick up the project skill.
On a host without Homeport, use the full apply and skip the workspace commands.

### Model Delegation

Reading a whole large file loads it into the agent's context. Following the
model-routing pattern from Spotify's Portal write-up, `~/.local/bin/bulk-read`
sends files with a question to a cheaper Codex reader (model set at the top of
the script) and prints only its answer, and
`~/.local/bin/bulk-read-guard` is a `PreToolUse` hook that denies unbounded
`Read` and `cat` of text files over 350 lines. The guard catches accidental
whole-file reads; it is not a security boundary. It is registered for
Claude Code in `home/.chezmoitemplates/claude-settings.json`, for Codex by
`home/dot_codex/hooks.json.tmpl`, and for Antigravity (`read_file` and
`run_command`) by `home/dot_gemini/config/modify_hooks.json.tmpl`. For a summary, use
`bulk-read --question "<specific question>" <file>...`. The command sends the
files verbatim. Use a search or bounded read for exact lines and edits.

`~/.local/bin/long-output-guard` is a Codex `PostToolUse` hook. When a Git diff
or a search prints over 16,000 bytes, it returns the beginning, the total line
count, and the commands that read the remaining ranges. It pages only read-only
commands, because reading on runs the command again. The limit comes from 45
days of Codex records: 95.5% of these outputs were shorter, and it is close to
the 350-line limit above at 45 bytes per line. Codex's own
`tool_output_token_limit` does not affect shell output in code mode.

Codex waits up to 5 minutes for a running command and returns as soon as it
finishes. `code_mode.default_exec_yield_time_ms` in
`home/dot_codex/private_config.toml.tmpl` covers the script cell; the waits
inside it have no setting or hook, so `home/dot_codex/AGENTS.md.tmpl` instructs
them.

Codex treats both guards as unmanaged hooks. After `chezmoi apply`, review and
trust them with `/hooks` in an interactive Codex session; until then Codex skips
them. Run `bash tests/test-delegation.sh` and
`bash tests/test-long-output-guard.sh` after changing the scripts, the limits,
or the hook registration.

## Shortcuts

### Shell Keybindings

| Keybinding | Action |
|------------|--------|
| `Ctrl+H` | FZF history search |
| `Ctrl+B` | FZF git branch checkout |
| `Ctrl+F` | FZF recent directory navigation (`cdr`) |
| `Ctrl+G` | GCloud configuration selector with login |
| `Ctrl+R` | FZF `ghq` repository search |
| `Ctrl+K` | Resume a recent Claude Code or Codex session for the current directory |

`Ctrl+K` lists the 100 most recently updated Claude Code and Codex sessions in total
for the current directory, with the first and latest prompts. The preview shows both
prompts in full. Set `FZF_SESSION_RESUME_LIMIT` to a positive integer to lower the
limit; values above 100 are capped at 100.

Codex sessions come from `$CODEX_HOME/sessions` and `~/.codex/sessions`. A session
stored in both homes is listed once. When it belongs to a home other than the
current one, the command line sets `CODEX_HOME` for `codex resume`. Compressed
`*.jsonl.zst` rollouts are not listed; use `codex resume` for them.

### Git

Git aliases (`git st`, `git ch`, `git chb`, `git ps`, `git pl`, `git ft`, `git cm`, `git br`, `git latest`, `git sync`) are defined in `home/dot_gitconfig.tmpl`.

| Command | Action |
|---------|--------|
| `git latest [branch]` | Fetch `origin/<branch>` (default: `origin/HEAD`), fast-forward the local branch without checking out the stale state first, and switch to it |
| `git sync [branch]` | Alias for `git latest --no-switch`: fast-forward the local default or named branch to `origin/<branch>` without switching branches |
| `lb` | Global alias that expands to a branch selected with FZF, as in `git checkout lb` |
| `gw` | Create or switch a worktree with FZF, newest first |
| `gw <branch>` | Open or create a worktree for a branch |
| `gwai [-c\|-x] <prompt>` | Create an AI-named worktree via `gw` and start Claude (`-c`, default) or Codex (`-x`) with the prompt |
| `gwai-worktree-name <prompt>` | Print the `YYMMDD-<Japanese name>` that `gwai` uses, generated by Claude Haiku; `YYMMDD-<client>-<Japanese name>` when the prompt names a client company |
| `gwc [-j jobs]` | Remove worktrees in parallel with multi-select confirmation |
| `mise run sync-base-branches [owner...]` | Fetch origin and fast-forward local `main`, `master`, `develop`, `staging`, and `production` in ghq repositories under each owner, or all repositories without an owner; branches with local-only commits stay unchanged |

On Linux, chezmoi deploys `worktree-prune.timer` but does not enable it. To check
`~/ghq` every day at 04:15, enable the timer manually:

```bash
systemctl --user daemon-reload
systemctl --user enable --now worktree-prune.timer
```

Once the timer is enabled, each run applies the cleanup. CCV's web UI controls
whether cleanup is enabled, the 1–365 day retention period, and whether merged
local branches are also deleted. A `{repo}-worktree/*` worktree is removed only
when both its latest project-file timestamp and latest CCV session timestamp
exceed the configured retention period. Session timestamps come from
`/api/projects`; for multiple project IDs the newest timestamp wins. Claude
project entries report their transcript directory's modification time, so
worktrees with those entries are kept. The API can omit a failed session
provider from an otherwise successful response. Cleanup keeps worktrees with
active sessions or local processes, Git changes, an unreferenced detached HEAD,
or unreadable Git state. Candidate checks repeat before removal, and Git
removes the worktrees without forcing. Ignored files can still be removed with
an otherwise clean worktree. A worktree whose files cannot all be deleted, such
as one with a non-empty directory that a container created as root, is kept
whole as `undeletable-content` and does not fail the run.

In merged-branch mode, a local branch is deleted only when its captured commit
is an ancestor of its upstream or the highest-priority existing
`origin/staging`, `origin/main`, or `origin/master`. Protected, detached, and
unmerged branches remain. Agent session logs are never deleted. Run
`prune-old-worktrees` without `--apply` to preview candidates.

On macOS, the `com.dotfiles.prune-merged-worktrees` LaunchAgent runs
`prune-merged-worktrees --apply` every day at 04:15, or once after waking if
the Mac was asleep, and logs to `~/Library/Logs/prune-merged-worktrees.log`.
It inspects the linked worktrees of every `ghq list` repository wherever they
live and removes one only when all of these hold: `git status` shows no changes
or untracked files, no process works inside it, it has been idle for two days,
no pull request for its branch is open, its HEAD is in the fetched default
branch or in the head of a merged or closed pull request, and file permissions
allow deleting everything inside it. It uses
`git worktree remove` without `--force` and keeps the branches. A failed `git`,
`gh`, or `lsof` lookup stops the run before anything is removed. The LaunchAgent
excludes the Codex review benchmark snapshots under `codex-review-bench/` and
leftover worktrees of the retired Orca app under `~/orca/workspaces/`; remove the
latter by hand. Run `prune-merged-worktrees --verbose` without `--apply` to
preview the decisions (preview mode still fetches `origin`'s default branch to
check ancestry). A manual run does not apply the LaunchAgent's exclusions.

### Docker

The `dc*` abbreviations require zsh-abbr, which only the macOS Brewfile installs.

| Alias | Action |
|-------|--------|
| `dc` | `docker compose` |
| `dcps` | `docker compose ps` |
| `dcud` | `docker compose up -d` |
| `dcudb` | `docker compose up -d --build` |
| `dcudf` | `docker compose up -d --force-recreate` |
| `dce` | `docker compose exec` with service selection |
| `dcl` | `docker compose logs` |
| `dcd` | `docker compose down` |
| `de` | Interactive `docker exec` with FZF |

### Claude Code

| Command | Action |
|---------|--------|
| `cl` | Launch Claude Code with repo-local MCP config when available |

### Hammerspoon

| Keybinding | Action |
|------------|--------|
| `Cmd+Space` | Launch, focus, or hide Antigravity |
| `Alt+Ctrl+H` | Apply the smart layout for the current display setup |
| `Alt+Ctrl+E` | Force the external display layout |
| `Alt+Ctrl+I` | Force the built-in display layout |
| `Cmd+Alt+J` | Move the active window to the other display and maximize it |

External display layout:

- Left 50%: Sublime Text (top 20%), Google Chrome (bottom 80%)
- Right 50%: unassigned

Built-in display layout:

- Top 80%: Sublime Text
- Full display area: Google Chrome

### Tmux

Default prefix: `Ctrl+b`

| Keybinding | Action |
|------------|--------|
| `prefix + I` | Install plugins with TPM |

Installed plugins:

- `tmux-plugins/tpm`
- `tmux-plugins/tmux-sensible`
- `nhdaly/tmux-better-mouse-mode`

## Encrypted Files

Sensitive files are managed with [`age`](https://github.com/FiloSottile/age) encryption.

The repository stores the `age` private key itself as a passphrase-protected file (`.age-key.age`). On the first `chezmoi apply`, that key is decrypted and cached at `~/.config/chezmoi/key.txt`. After that, the passphrase is not required again on the same machine.

The same cached identity can be backed up to the **Personal / chezmoi age key** Document in 1Password:

```bash
bash bootstrap/age-key.sh backup
```

The backup command downloads the saved document again, compares it with the original identity, and verifies that it decrypts this repository's encrypted SSH configuration. An existing document with different contents is not overwritten.

### Encrypted Paths

| Source | Deployed To |
|--------|-------------|
| `home/private_dot_ssh/encrypted_private_config.age` | `~/.ssh/config` |
| `home/private_dot_config/gcloud/configurations/encrypted_config_*.age` | `~/.config/gcloud/configurations/` |
| `home/private_dot_config/gcloud/encrypted_private_config-map.age` | `~/.config/gcloud/config-map` |
| `home/private_dot_config/private_ccv-preview/encrypted_private_local.env.age` | `~/.config/ccv-preview/local.env` (Linux only) |
| `home/.age-key.age` | `~/.config/chezmoi/key.txt` |

### Add a New Encrypted File

```bash
chezmoi add --encrypt <file>
```

### Install `age`

The encrypted files use a post-quantum hybrid recipient (ML-KEM-768 + X25519), which requires `age` 1.3.0 or later. chezmoi needs `age` before `mise install` runs, so bootstrap installs it first: the macOS Brewfile and, on Linux, `mise install age` from the managed mise configuration (Ubuntu's apt package is too old). The chezmoi templates prefer mise installs and skip any `age` older than 1.3.0.

### First-Time Setup on a New Machine

With 1Password, restore the identity from a repository checkout before initializing chezmoi:

```bash
bash bootstrap/age-key.sh restore
make -C bootstrap minimal
```

This requires `op`, `age`, `jq`, and `python3`, plus a signed-in 1Password account. See the [bootstrap recovery instructions](bootstrap/README.md#age-key-backup-and-restoration) to install the tools before chezmoi is initialized. Restoration validates the downloaded key before installing it with mode `600`, and refuses to overwrite an existing file or symlink at `~/.config/chezmoi/key.txt`.

To initialize with the repository key's passphrase, run the bootstrap without restoring the key:

```bash
make -C bootstrap standard
```

You will be asked for the passphrase once to decrypt the repository key. On Linux, that happens [after the plan finishes](bootstrap/README.md#encrypted-files-after-standard).

## References

- https://www.chezmoi.io/
- https://mise.jdx.dev/
