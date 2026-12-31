# Dotfiles Repository Instructions

## Source and Deployment

- This repository manages macOS and Ubuntu dotfiles with chezmoi. `.chezmoiroot` selects `home/`; only that directory deploys to `$HOME`. Root files, `bootstrap/`, and `scripts/` are repository-only.
- Edit sources under `home/`, not deployed files. Verify target mappings when adding or moving files; declare stale targets in `home/.chezmoiremove`.
- chezmoi names: `dot_` → `.`, `private_` → restricted permissions, `.tmpl` → Go template, `executable_` → executable permissions.
- Inspect `chezmoi diff` before applying. Apply and validate managed changes before any requested commit or push; stop if apply requires an unresolved overwrite decision.

## Instruction Sources

- `home/AGENTS.md` holds global rules; root `AGENTS.md` holds repository rules. Root `CLAUDE.md` imports this file.
- Templates in `home/dot_{claude,codex,gemini}/` include `home/AGENTS.md` and add only product-specific tool behavior. Do not duplicate rules across layers.
- Shared skills live in `home/dot_claude/skills/` and are linked into `~/.agents/skills/`. Repository-only skills live in `.agents/skills/` and have discovery links in `.claude/skills/`. Use the repository skill `my-skill-creator` before editing a `SKILL.md`. The Homeport orchestrator skill is deployed separately under its existing workspace.
- Put language- and tool-specific rules in `home/AGENTS.md` so every agent shares them; do not add Claude-only `rules/*.md`.

## Environment Variables

- Add environment variables only for secrets or values that differ between actual execution environments. For non-secrets, identify at least two environments requiring different values.
- Use CLI options for per-run behavior, repository configuration for policy, and code constants for fixed values.
- Before adding, renaming, or removing a variable, inspect its producers, consumers, tests, templates, and deployment settings. Keep one source of truth and update templates together.

## Verification

For repository changes:

```bash
prek run --files <changed-files>
bash scripts/check-stale.sh
```

For agent instructions or shell tool management, also run:

```bash
mise run check-agent-environment
bash tests/test-rtk-rewrite-hook.sh
bash tests/test-delegation.sh
```

- After managed changes, apply the affected targets and verify `chezmoi diff` plus deployed behavior.
- Shell changes require a fresh shell or `source ~/.zshrc`. Hammerspoon changes require `hs -c "hs.reload()"` or the documented AppleScript path. Use bootstrap dry-run modes when available.

## Configuration Details

- Bootstrap profiles: `make -C bootstrap full`, `standard`, or `minimal`.
- Tools are managed in `home/private_dot_config/mise/config.toml`. After adding one, run `mise install` and verify its shim in a clean shell.
- Claude Code runs matching hooks in parallel and keeps only one `updatedInput`, so register only one Bash hook that changes the command. That hook is `rtk-rewrite.sh`: it delegates rewriting and permission decisions to `rtk rewrite` (preserve its exit-code protocol) and calls `ensure-mise-path.sh` to add the mise PATH to every command. `bulk-read-guard` only denies. Reproduce compatibility issues with installed RTK before adding guards.
- Edit Claude settings in `home/.chezmoitemplates/claude-settings.json`; `home/dot_claude/settings.json.tmpl` deploys it and replaces any local edits.
- Delegation commands and the read guard live in `home/dot_local/bin/`. The guard is registered in the Claude settings template, `home/dot_codex/hooks.json.tmpl`, and `home/dot_gemini/config/modify_hooks.json.tmpl`. `long-output-guard` is Codex-only. Codex requires trust through `/hooks` after apply.
