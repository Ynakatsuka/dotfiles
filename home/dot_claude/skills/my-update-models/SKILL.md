---
name: my-update-models
description: >-
  Check the latest Claude (Anthropic), OpenAI Codex, and Google Gemini model
  releases from official primary sources, update model selections in this
  dotfiles repo, and update the Claude Code, Codex, and Antigravity (agy) CLIs
  through their configured managers. Every run checks both the model settings and CLI for the
  selected provider, then scans the invoking repository for hardcoded model IDs.
  Use when the user asks to "モデル更新", "モデルを最新に", "最新モデル確認",
  "Codex/Claude Code/agy本体の更新", "model bump", "update models", or
  "update agent CLIs". Do NOT use for one-off model selection in a single
  conversation, general model questions, or unrelated package updates.
---

# Update Models and Agent CLIs

Refresh the default model selections in this dotfiles repo using the latest
official release information from Anthropic, OpenAI, and Google. Update the
Claude Code, Codex, and Antigravity (`agy`) CLIs through their configured managers, then
sweep the invoking repository for any hardcoded model IDs that should be bumped
too.

## Targets

Read the provider from the user's request: `claude`, `codex`, `gemini`, or `all`.
Treat an omitted provider as `all`. Every target always includes its model
settings, CLI, and the invoking repository's model-ID scan.

- `claude` — Anthropic model settings and native Claude Code
- `codex` — OpenAI model settings and mise-managed Codex CLI
- `gemini` — Gemini model pins used through Antigravity and the natively installed `agy`
- `all` — all three model settings and CLIs

Reject unknown providers before making network calls.

Examples:

```text
$my-update-models          # all model settings, CLIs, and the repo scan
$my-update-models codex    # Codex model settings, CLI, and the repo scan
$my-update-models gemini   # Gemini model pins, agy, and the repo scan
```

## Dotfiles Config Files

All paths are relative to the dotfiles repository root (`~/ghq/github.com/Ynakatsuka/dotfiles/`).
Always edit in the ghq repo, never in `~/`.

| File | Field | Example value | Notes |
|---|---|---|---|
| `home/.chezmoitemplates/claude-settings.json` | top-level `model` | `"opus"` | Default Claude Code model alias. Effort is managed separately via the top-level `effortLevel`. |
| `home/.chezmoitemplates/claude-settings.json` | `autoUpdatesChannel` | `"latest"` | Native Claude Code update channel. Read it when checking or updating the CLI; do not change it unless requested. |
| `home/.chezmoitemplates/claude-settings.json` | `modelSettings.<full model ID>.effortLevel` | `claude-opus-5-6`: `"high"` | Effective effort for Opus 5.5 and newer: Claude Code ignores the top-level `effortLevel` for them in user settings and falls back to the model default. When the `model` alias moves to a new model, rename this key and the assertion in `tests/test-my-pr-review-input.sh`. |
| `home/dot_codex/private_config.toml.tmpl` | `model`, `[agents].default_subagent_model` | `"gpt-6.2-sol"` | Codex CLI default and subagent models (full IDs, not aliases). |
| `home/dot_local/bin/executable_{bulk-read,code-write}` | `BULK_READ_MODEL`, `CODE_WRITE_MODEL` | `"gpt-6-luna"` | Cheaper delegated reader and writer models. |
| `home/dot_claude/skills/my-pr/` | Reviewer C `-c 'model=...'` in `run-codex-review.sh` | `"gpt-6.2-sol"` | Pinned review model; my-pr's review reference and `test-my-pr-review-input.sh` repeat it. |
| `home/dot_claude/skills/my-pr/` | Reviewer B `--model` in `run-claude-review.sh` | `opus` | Claude reviewer alias. |
| `home/dot_claude/skills/my-japanese-editor/` | `ANTIGRAVITY_MODEL` and `ANTIGRAVITY_EFFORT` in `rewrite_with_antigravity.py` and its Antigravity reference | `gemini-helium-medium` | Antigravity model pinned by a tested workflow. Choose replacements from `agy models`; keep the effort matching the model suffix. |
| `home/dot_claude/skills/my-debate/` | `ASTRA_MODEL`, `OPUS_MODEL`, `GEMINI_JUDGE_MODEL`, and `GEMINI_JUDGE_EFFORT` in `debate_runner.py`, `SKILL.md`, and its protocol reference | `gpt-6.3-astra`, `opus`, `gemini-4-neon-high` | Multi-round debate participants and optional blind Gemini judge. |

Do NOT modify model IDs that appear inside skill examples. Those are illustrative only.

## CLI Management

Keep the configured split ownership. Do not migrate a CLI to another
manager as part of this skill.

| CLI | Expected manager | Current version | Latest/install/update command |
|---|---|---|---|
| Codex | mise entry `npm:@openai/codex = "latest"` | `codex --version` | Latest: `mise latest npm:@openai/codex`; install: `mise install npm:@openai/codex@latest`; update: `mise upgrade npm:@openai/codex --yes` |
| Antigravity (`agy`) | Native installer (`https://antigravity.google/cli/install.sh`) at `~/.local/bin/agy` | `agy --version` | Latest: `gh release list -R google-antigravity/antigravity-cli --exclude-pre-releases --limit 1`; update: `agy update` |
| Claude Code | Anthropic native installer under `~/.local/share/claude/versions/` | `claude --version` | Check the configured channel and official releases; update with `claude update` |

For Codex, first verify the expected mise entry and inspect the installed
state:

```bash
mise ls --json npm:@openai/codex
```

If the selected package is configured but not installed, report its installed
version as `not installed` and propose the table's `mise install` command. This
is not an ownership mismatch. For an installed mise package, resolve the
executable with `command -v`, inspect the symlink with `realpath`, and run its
version command. Resolve Claude Code and `agy` the same way before proposing an update.

Stop and report an ownership mismatch if the configured manager or resolved
executable differs from the table. Do not fall back to `npm install -g`,
`curl | sh`, or another installer. For Claude Code, also stop if
`DISABLE_UPDATES=1` prevents manual updates.

## Primary Sources

Use primary sources only. If a required primary source is unavailable, report
the failure and stop before proposing or applying an update.

### Anthropic (Claude / Claude Code)
- Models overview: https://docs.anthropic.com/en/docs/about-claude/models/overview
- API pricing: https://platform.claude.com/docs/en/about-claude/pricing
- News: https://www.anthropic.com/news
- Claude Code setup and updates: https://docs.anthropic.com/en/docs/claude-code/setup
- Claude Code release notes: https://docs.claude.com/en/release-notes/claude-code
- Claude Code releases: https://github.com/anthropics/claude-code/releases

### OpenAI (Codex)
- Models reference: https://platform.openai.com/docs/models
- API pricing: https://developers.openai.com/api/docs/pricing
- Prompt caching: https://developers.openai.com/api/docs/guides/prompt-caching
- News: https://openai.com/news
- Codex CLI repo (releases / changelog): https://github.com/openai/codex

### Google (Gemini)
- Models reference: https://ai.google.dev/gemini-api/docs/models
- API pricing: https://ai.google.dev/gemini-api/docs/pricing
- Context caching: https://ai.google.dev/gemini-api/docs/caching
- Antigravity CLI releases: https://github.com/google-antigravity/antigravity-cli/releases
- Antigravity CLI changelog: https://antigravity.google/docs/cli/commands/changelog/ (also `agy changelog`)
- Models available to `agy`: run `agy models`; pin only IDs it lists

## Workflow

Steps 1–8 are read-only. Change nothing until step 9 is settled.

1. **Parse scope.** Resolve the provider using the default and validation rules
   above. Report the selected provider(s), model settings, CLIs, and invoking
   repository before continuing.
2. **Read current state.** Open the managed model settings for the selected
   provider(s), verify each selected CLI's ownership, and capture the current
   model values and installed CLI versions. Report the current state up front.
3. **Fetch latest info.** Use WebFetch on the primary sources. If a required
   source cannot be read, report the failure and stop before proposing an
   update. Fetch only information required by the selected provider(s):
   - Newest available model IDs (new Claude family generation, new
     `gpt-*` release, new `gemini-*` generation)
   - Release date and any deprecation notice on the currently configured model
   - Whether a new alias has been introduced (e.g., a new Claude family)
   - When a model update is available, the current and proposed models' API
     prices, including every published cache write, cache read/hit, and cache
     storage rate
   - Latest selected CLI versions. Use `mise latest npm:@openai/codex` for
     Codex and the newest non-prerelease GitHub release for `agy`. For Claude Code
     on the `latest` channel, use the official GitHub release and cross-check it
     against the changelog. For another channel, report the channel explicitly
     and use only a target documented for it.
4. **Compare models.** Build a short table:
   `file | field | current | proposed | reason`. Note trade-offs (capability,
   latency, cost) when relevant.
5. **Compare prices when an update is available.** Build the pricing table
   defined below, with adjacent `current` and `proposed` rows for every model
   change. Show it with the confirmation in step 9, or in the final report when
   the work was already approved. Omit it only when no model update is
   available.
6. **Compare CLIs.** Build a short table:
   `CLI | manager | installed | latest | action`.
7. **Scan the invoking repository.** Find and classify hardcoded model IDs as
   described in Repo Scan below.
8. **Scan the Homeport user config.** When a Claude model update is proposed and
   `~/.claude-code-viewer/` exists, find stale IDs as described in Homeport User
   Config below.
9. **Confirm once.** Follow Confirmation below.
10. **Update selected CLIs.** Run only the approved install or update command
    from the CLI Management table. For a mise-managed CLI, use `mise install`
    when it is configured but absent and `mise upgrade` when it is installed.
    Run `mise reshim --force` once after any successful mise install or upgrade.
    If a command fails, surface the error and stop that update; do not switch
    installers or claim partial success as complete.
11. **Verify CLI updates.** Re-resolve each updated executable, run its
    `--version` command, and compare the result with the proposed version. Report
    an error if the executable moved to an unexpected manager or the installed
    version did not change as expected.
12. **Apply approved model edits.** Edit the ghq repo with the Edit tool. Change
    one field per edit.
13. **Update and run the tests for edited config.** Repository tests assert
    managed defaults, so a model edit is incomplete until they match. Tests live
    in `tests/`, in skill `tests/` directories, and in `*.test.mjs` files. For
    each edited file and old value, list the tests that read the file or pin the
    value, then update only assertions of the managed default in the same change:
    ```bash
    rg -l -F -e '<edited file name>' -e '<old value>' -g '**/tests/**' -g '*.test.mjs'
    ```
    Leave fixtures that deliberately use an older ID. From the repository root,
    run each affected test by its registered name (`bash tests/test.sh --list`)
    with `bash tests/test.sh <test-name>...`. Fix failures caused by this change.
    If a failure cannot be fixed, report its output and ask before going further.
14. **Apply approved repo-scan and Homeport edits.** Follow the sections below.
15. **Finish the approved scope.** Commit, open a PR, merge, and apply only as
    far as the request or the confirmation covers, in the order the repository
    instructions require. For the steps left out, tell the user how to run them.
    The chezmoi source dir is the ghq clone, so the canonical deploy sequence is:
    ```bash
    chezmoi git pull -- --ff-only
    chezmoi diff
    chezmoi apply -v
    ```
16. **Verify model config changes.** After `chezmoi apply`, read `~/.codex/config.toml`,
    `~/.claude/settings.json`, and the deployed copies under `~/.claude/skills/`
    to confirm the change landed.

## Confirmation

Ask at most once per run, and never about something already approved.

- **Already approved.** When the request or an approval (including an approved
  Inbox card) states the scope, carry it out to the end without asking and
  report only the results, with the price table.
- **Otherwise**, after all investigation, ask one question (a single question-tool
  call or message) that covers everything not yet approved:
  - the items, each of which the user can accept or decline on its own: each
    model config edit, each CLI update, the repo-scan candidates, and the
    Homeport user config values;
  - how far to go: local edits only, PR, merge, and `chezmoi apply`.

  Do not ask again at a later step. If the user picks a different choice, follow
  it.
- **Stop and ask again** only for something the approval does not state: a major
  version bump of a CLI or model, a breaking change, a new or higher cost
  (including a model priced above the current one), data deletion, a check
  failure you cannot fix, or a change that differs from what was approved, such
  as another version or model.
- In a repository with team review, mark a PR ready or merge it only when the
  user explicitly asked for that.

## Model Price Comparison

When at least one configured model has a newer proposed model, ALWAYS show both
the current and proposed models in this exact table shape:

| Provider | Role | Model | Input | Cache write | Cache read/hit | Cache storage | Output | Pricing basis |
|---|---|---|---:|---:|---:|---:|---:|---|
| ... | current | ... | ... | ... | ... | ... | ... | ... |
| ... | proposed | ... | ... | ... | ... | ... | ... | ... |

Use the public paid, standard, on-demand API tier as the common comparison
basis unless the configured model is available only through another documented
tier. State the currency and units, normally `USD per 1M tokens`; include
`per hour` for cache storage. Preserve context-length bands and other pricing
thresholds instead of choosing the cheapest row. If the CLI or subscription
plan bills differently from the API, say that the API prices are comparison
figures and do not represent the subscription charge.

Never leave a cache column blank and never use an unexplained dash. Copy every
applicable cache rate from the provider's official pricing page:

- Include all cache-write durations when they have different rates, such as
  5-minute and 1-hour writes.
- Include both the cached-input/read rate and token-hour storage rate when the
  provider prices them separately.
- If the official pricing scheme has no separate charge for a cache operation,
  write `not separately charged` and cite the official source.
- If the provider does not publish any input, cache, storage, or output rate,
  write `not published (checked YYYY-MM-DD)` in that cell. Do not substitute a
  sibling model's price or infer a value.

Put the official pricing link in `Pricing basis` for each row. Use the same
pricing basis for the current and proposed rows so the comparison is valid.

## Repo Scan (hardcoded model IDs)

Sweep the **current working directory's repository** (the one the user invoked
the skill from) for hardcoded model IDs that also need bumping.

1. **Determine the repo root.**
   ```bash
   git rev-parse --show-toplevel
   ```
   If the command fails (not a git repo), skip the scan and tell the user.

2. **Search for model-ID patterns.** Run `rg --hidden` at the repo root with
   this regex (`--hidden` keeps `.github/` in scope; `.gitignore` still applies):
   ```
   claude-(fable|opus|sonnet|haiku)-[0-9]|gpt-[0-9]|gemini-[0-9]|\bo[134](-mini|-preview)?\b
   ```
   Prioritize these globs on the first pass:
   - `.github/workflows/**/*.{yml,yaml}` — GitHub Actions
   - `**/*.py` — Python code
   - `**/*.{sh,bash,zsh}` — shell scripts
   - `**/*.{ts,tsx,js,jsx,mjs}` — Node / TypeScript clients
   - `**/*.{toml,json,yaml,yml}` — app configs (skip lockfiles)

3. **Classify each hit** before proposing edits:
   - **Update candidate:** production code, CI workflow, deployment config,
     CLI wrapper, Dockerfile.
   - **Leave alone:**
     - documentation examples, changelog entries, migration notes
     - test fixtures, recorded cassettes, VCR tapes, golden snapshots, except
       assertions of a default that this run changed (handle those as update
       candidates)
     - lockfiles, vendor dirs (`node_modules/`, `.venv/`, `dist/`, `build/`)
     - files under `.claude/skills/` or `home/dot_claude/skills/` that only
       illustrate a model name
     - comments that intentionally name a legacy model for historical reasons
     - the dotfiles config files already handled in the previous section

4. **List candidates** for the confirmation in a table:
   `path:line | current | proposed | category`.
   List skipped hits on a separate short line (one reason each).

5. **Apply the approved candidates** after the dotfiles edits, without asking
   again. Edit one occurrence at a time. If the same model ID appears many times
   in a single file with identical context, use `replace_all`; otherwise edit
   per-site to preserve surrounding context.

6. **Re-run the grep** after edits to confirm no stale IDs remain in the
   candidates you chose to update.

## Homeport User Config

Homeport keeps model IDs outside this repo, in `~/.claude-code-viewer/`. A
default bump in dotfiles and Homeport does not touch them, so old IDs keep
running work. For a Claude model update, run step 1 during investigation and
steps 2–5 only after the item is approved.

1. **Find stale IDs.** List every ID of the replaced family, such as
   `claude-opus-5-5` or `claude-sonnet-5-5`:
   ```bash
   jq -c '.taskRouting' ~/.claude-code-viewer/user-config.json
   rg -n 'claude-(opus|sonnet|haiku|fable)-[0-9]' ~/.claude-code-viewer/custom-agents/definitions
   ```
   Leave `custom-agents/project-tasks/` and other past records unchanged.
2. **Replace only the same family's newer version.** Change `claude-opus-5-5`
   to `claude-opus-5-6`, never to another family. Keep candidate order, effort,
   other families (Haiku, Fable, Codex, agy), and rows that do not use the
   old ID unchanged.
3. **Prefer Homeport's API or settings screen for `taskRouting`.** Back up
   `user-config.json` as `user-config.json.bak-<YYYYMMDD>` first. Build the
   new table with `jq` from `.taskRouting`, then send it with
   `PUT /api/task-routing` on the local Homeport server.
4. **Edit custom agent definitions directly.** Back up the directory as
   `definitions.bak-<YYYYMMDD>` first, change the `"model"` line of each
   definition with a one-line `sed`, and run `jq -e .` on each file. Homeport
   reads definitions from disk on every request, so no restart is needed.
5. **Verify.** Show before and after values with `jq`, and run
   `check_task_routing` (or `POST /api/internal/task-routing/check`) for each
   task kind whose first candidate changed. If a stored table is rejected or
   the server does not pick up the change, report it and ask before
   restarting Homeport.

## Notes

- Claude Code uses friendly aliases (`opus`, `sonnet`, `haiku`). Anthropic
  rotates the underlying model behind each alias on release, so the alias
  itself usually does not need to change. Switch the alias only when picking
  a different family (e.g., dropping from `opus` to `sonnet` for cost) or
  when a new family ships.
- Codex uses full model IDs. Always update to a specific ID announced on
  the OpenAI models page or the Codex CLI release notes.
- Antigravity model IDs carry an effort suffix (e.g., `gemini-4-hydrogen-medium`).
  Copy IDs exactly as `agy models` prints them; a newer Gemini generation may
  appear there before the pinned workflow is retested.
- If the new model has different reasoning controls, also re-evaluate
  `model_reasoning_effort` in `home/dot_codex/private_config.toml.tmpl` and `effortLevel` /
  `modelSettings.*.effortLevel` in `home/.chezmoitemplates/claude-settings.json`.
