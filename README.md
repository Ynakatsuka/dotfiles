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

No Git clone required. Fastest path for a user-local Linux setup:

```bash
DOTFILES_SOURCE="$HOME/ghq/github.com/Ynakatsuka/dotfiles" && \
sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin" && \
  "$HOME/.local/bin/chezmoi" -S "$DOTFILES_SOURCE" init --apply Ynakatsuka/dotfiles && \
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

### Tests

Run every repository test from one command, or list and select cases by name:

```bash
bash tests/test.sh
bash tests/test.sh --list
bash tests/test.sh test-delegation my-handoff
```

The runner covers `tests/test-*.sh`, `tests/test-*.zsh`, the Japanese editor's Python unit tests, and the handoff Node tests. It checks required tools before running selected cases and reports all failures at the end. `test-prune-old-worktrees` uses GNU `date` and `touch`, so the full suite reports it as skipped on macOS; selecting it there is an error. CI runs the full suite on Linux.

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
   the app, so a terminal `CODEX_HOME`, such as the one Orca sets, would make
   the app start with that Codex home instead of `~/.codex`.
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

### RTK Command Rewriting

RTK reduces token-heavy shell output. Codex is instructed to invoke it directly, while Claude Code uses the Bash `PreToolUse` hooks in `home/.chezmoitemplates/claude-settings.json`:

- `bulk-read-guard` denies unbounded reads of text files over 350 lines (see Model Delegation).
- `rtk-rewrite.sh` delegates supported commands to `rtk rewrite`, then calls `ensure-mise-path.sh` to put mise-managed tools on `PATH`, whether or not RTK rewrote the command.

Claude Code runs these hooks in parallel and keeps only one rewritten command, so `ensure-mise-path.sh` is not registered separately.

In plan mode, `rtk-rewrite.sh` leaves commands unchanged, because rewritten read-only commands would require approval.

Run `bash tests/test-rtk-rewrite-hook.sh` after changing RTK, either script, or the registered Bash hooks.

### Model Delegation

Reading a whole large file loads it into the agent's context. Following the
model-routing pattern from Spotify's Portal write-up, `~/.local/bin/bulk-read`
sends files with a question to a cheaper Codex reader (model set at the top of
the script) and prints only its answer, `~/.local/bin/code-write`
has the same model write a predictable file (tests, scaffolding, pattern
copies) in place and returns only a path and summary, and
`~/.local/bin/bulk-read-guard` is a `PreToolUse` hook that denies unbounded
`Read` and `cat` of text files over 350 lines. The guard catches accidental
whole-file reads; it is not a security boundary. It is registered for
Claude Code in `home/.chezmoitemplates/claude-settings.json` and for Codex by
`home/dot_codex/hooks.json.tmpl`; the shared `my-bulk-read` and
`my-code-write` skills under `~/.claude/skills/` are linked into
`~/.agents/skills/` and tell both agents when to delegate.

Codex treats the guard as an unmanaged hook. After `chezmoi apply`, review and
trust it with `/hooks` in an interactive Codex session; until then Codex skips
it. Run `bash tests/test-delegation.sh` after changing any of the scripts,
the threshold, or the hook registration.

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

Codex sessions come from `$CODEX_HOME/sessions`, `~/.codex/sessions`, and each
Orca account home under `codex-accounts/*/home/sessions` in Orca's data directory
(`$ORCA_USER_DATA_PATH`, otherwise `~/Library/Application Support/orca` on macOS
or `${XDG_CONFIG_HOME:-~/.config}/orca` on Linux). A session stored in several
homes is listed once. When it belongs to a home other than the current one, the
command line sets `CODEX_HOME` for `codex resume`. Compressed `*.jsonl.zst`
rollouts are not listed; use `codex resume` for them.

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
| `gwai-orca` | Create an AI-named top-level Orca worktree in the selected workspace's repository and start Claude (default), Codex, or Antigravity (optional `--model`) |
| `gwai-worktree-name <prompt>` | Print the `YYMMDD-<Japanese name>` that `gwai` and `gwai-orca` use, generated by Claude Haiku; `YYMMDD-<client>-<Japanese name>` when the prompt names a client company |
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
exceed the configured retention period. A worktree with no session history is
evaluated using its project-file timestamp alone. In merged-branch mode, a local
branch is deleted only when its captured commit is an ancestor of its upstream
or the highest-priority existing `origin/staging`, `origin/main`, or
`origin/master`.
Protected, detached, and unmerged branches remain. Agent session logs are never
deleted. Run `prune-old-worktrees` without `--apply` to preview candidates.

On macOS, the `com.dotfiles.prune-merged-worktrees` LaunchAgent runs
`prune-merged-worktrees --apply` every day at 04:15, or once after waking if
the Mac was asleep, and logs to `~/Library/Logs/prune-merged-worktrees.log`.
It inspects the linked worktrees of every `ghq list` repository wherever they
live, including Orca workspaces, and removes one only when all of these hold:
`git status` shows no changes or untracked files, no process works inside it,
Orca neither pins it nor runs a terminal in it, it has been idle for two days,
no pull request for its branch is open, and its HEAD is in the fetched default
branch or in the head of a merged or closed pull request. Orca worktrees are
removed through `orca worktree rm`; others through `git worktree remove`
without `--force`, keeping their branches. When Orca is not running, worktrees under `~/orca/workspaces` are kept while
other repositories' worktrees are still pruned. A failed `git`, `gh`, `orca`, or
`lsof` lookup stops the run before anything is removed. The Codex review
benchmark snapshots under `codex-review-bench/` are excluded. Run
`prune-merged-worktrees --verbose` without `--apply` to preview the decisions
(preview mode still fetches `origin`'s default branch to check ancestry).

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
| `Alt+Ctrl+L` | Maximize Orca when no external display is connected |

External display layout:

- Left 50%: Sublime Text (top 20%), Google Chrome (bottom 80%)
- Right 50%: Orca (full height)

Built-in display layout:

- Top 80%: Sublime Text
- Full display area: Google Chrome, Orca

### Orca

Run `aio` in Raycast to create an AI-named top-level worktree in the selected Orca workspace's repository and start a Claude (default), Claude (Fable), Codex, or Antigravity session.
While it runs, a Hammerspoon alert shows the current step.

After installing Orca on a new machine, create the non-secret browser profile managed by these dotfiles:

```bash
orca-browser-setup
```

The command starts Orca when needed and idempotently creates an imported-session profile named `Work`.
It exits successfully without changing anything when the platform-specific Orca CLI is not installed.
Then open **Settings > Browser > Session & Cookies** and import the required Chrome work profile into `Work`.
Cookies, passwords, profile IDs, and browser storage remain machine-local and are never stored in this repository.
Orca installs and updates the shared `orca-cli` skill itself, so agents use the CLI contract of the installed Orca version. On a new machine, run `orca skills install --skill orca-cli`; these dotfiles do not manage that skill.

Dotfiles sets Claude as Orca's default agent, enables `refreshLocalBaseRefOnWorktreeCreate`, shares `~/.zsh_history` across worktrees, keeps the manual workspace order, and adds the `Mark workspace Done` Quick Command.
`chezmoi apply` writes these settings to Orca's `profile-state.db` with `orca-apply-settings`. Orca overwrites that database while it runs, so the apply defers the change while Orca is open; run `orca-apply-settings --restart` to quit Orca, apply, and relaunch it.
Orca updates itself through its in-app updater; `mise run maintenance` skips its Homebrew Cask.
Orca fetches remote base refs during worktree creation; this setting also updates the corresponding local branch when it can safely fast-forward.
No manual pull is needed for each new workspace. Without a repository-specific base ref, Orca prefers `origin/HEAD`; set a repository override when development uses a different branch, such as `origin/staging`.
Fetch failures can leave Orca using an older ref, so this does not guarantee the latest remote commit when fetching fails.

Orca starts Claude with `CLAUDE_CONFIG_DIR` set to each account's `claude-profiles/<id>/home`, where Claude Code 2.1.347 and later no longer reads `~/.claude` instructions.
On macOS, every `chezmoi apply` runs `orca-claude-instructions`, which gives each account without one a `CLAUDE.md` that imports `~/.claude/CLAUDE.md` and, when `~/.claude/rules` has entries, a `rules` link to it. Existing files and links in an account are left unchanged.

Claude sessions run the `orca-claude-hook` hook. Orca normally announces "Agent Task Complete" when a turn only waits for background work, such as a `run_in_background` shell, a background agent, or a monitor. The hook keeps a guard in Orca's `~/.orca/agent-hooks/claude-hook.sh` that drops that Stop, so the pane stays working and the only banner arrives when Claude finishes after the work completes. Orca rewrites the script at every app start; the hook reinstalls the guard at the next Claude session start or prompt.
A turn that leaves a never-ending process running, such as a dev server, keeps the pane working and gets no banner.
Session crons, such as `/loop`, still produce a banner for each turn unless background work is also running.

The hook does not change the workspace board status, so workspaces stay in their sidebar group until you move them. The `Mark workspace Done` Quick Command runs `orca-workspace-done` to move the current workspace to Done.

| Keybinding | Action |
|------------|--------|
| `Cmd+Shift+Right` / `Cmd+Shift+Left` | Move to the next / previous tab |
| `Cmd+Alt+Right` / `Cmd+Alt+Down` | Focus the next terminal pane |
| `Cmd+Alt+Left` / `Cmd+Alt+Up` | Focus the previous terminal pane |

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
chezmoi -S "$HOME/ghq/github.com/Ynakatsuka/dotfiles" init https://github.com/Ynakatsuka/dotfiles.git
chezmoi apply -v
```

This requires `op`, `age`, `jq`, and `python3`, plus a signed-in 1Password account. See the [bootstrap recovery instructions](bootstrap/README.md#age-key-backup-and-restoration) to install the tools before chezmoi is initialized. Restoration validates the downloaded key before installing it with mode `600`, and refuses to overwrite an existing file or symlink at `~/.config/chezmoi/key.txt`.

To initialize with the repository key's passphrase:

```bash
chezmoi -S "$HOME/ghq/github.com/Ynakatsuka/dotfiles" init https://github.com/Ynakatsuka/dotfiles.git
chezmoi apply -v
```

You will be asked for the passphrase once to decrypt the repository key.

## References

- https://www.chezmoi.io/
- https://mise.jdx.dev/
