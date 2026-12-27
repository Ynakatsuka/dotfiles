# Debate Protocol Reference

Detailed rules implemented by `scripts/debate_runner.py` for multi-round Astra vs. Opus debates.

## Roles and Anonymization

- At run start, `scripts/debate_runner.py` randomly assigns `Participant A` and `Participant B` to `astra` (`codex exec -m gpt-6.3-astra`) and `opus` (`claude -p --model opus`), keeping `blind_labels` unset in `manifest.json` while rounds execute and recording the mapping once rounds complete.
- Generated headings and claim IDs never include vendor or model names, and prompts forbid self-identification. Free-text contents of `brief.md` and participant prose are passed through verbatim so legitimate technical citations are not corrupted; avoid putting participant hints in `brief.md`.
- The orchestrator unblinds labels only when generating the final `report.md` and final `manifest.json`.
- `--out-dir` must be a fresh directory outside `--repo-root` (only the input `brief.md` may already exist there) and is restricted to owner-only permissions (`0700`).

## Modes

### `debate` (default)

Automatic runs for machine learning experiments use this mode even when a draft plan exists, so that both participants propose their own plan.

1. **Round 1 (Blind Parallel)**: Both participants read the exact same `brief.md` independently and emit structured JSON matching `assets/round1.schema.json` (plus runtime checks requiring at least one claim and non-whitespace required strings).
2. **Round 2 (Structured Cross-Exam)**: Each participant receives a compact Blackboard ledger of the opponent's Round 1 claims (namespaced `A-R1-1`, `B-R1-1`, ...; Round 2 new claims become `A-R2-1`, `B-R2-1`, ...) and responds using `assets/critique.schema.json`.
3. **Round 3 (Conditional Final Position)**: Runs only when Round 2 did not converge and `--max-rounds` is `3`. Both participants focus strictly on the remaining contested points and sharpen their final stance, `flip_conditions`, and `minority_report`.

### `redteam`

Use `--mode redteam` when an existing proposal, design doc, or plan needs adversarial stress-testing:

- **Proposer** (default `opus`, override with `--proposer astra`): Round 1 builds the strongest concrete defense and implementation plan for the proposal, stating explicit assumptions and why alternatives lose.
- **Challenger** (the other model): Round 1 independently attacks the proposal in `brief.md`, hunting failure modes, hidden constraints, broken assumptions, and stronger counter-proposals without seeing Proposer's Round 1 defense.
- Round 2 and conditional Round 3 proceed with the same typed critique and convergence rules.

## Anti-Sycophancy Rules

The prompts enforce these epistemic rules on every cross-examination turn:

- Never agree out of politeness. Every `concede_with_reason` must cite the exact opponent claim ID and evidence that overturned a prior assumption.
- Ground every `refute`, `challenge`, and `qualify` in primary evidence: `file:line`, concrete failure scenario, specification, or quantified trade-off.
- Do not invent a weak compromise when a disagreement reflects a genuine product or priority trade-off. Record it under `remaining_tensions` and state a falsifiable `flip_conditions` entry ("Adopt the other option if X holds").

## Deterministic Convergence Gate

After Round 2, the script stops without running Round 3 if and only if **both** participants satisfy all four conditions:

1. Every opponent Round 1 canonical claim ID is addressed in `responses`.
2. `remaining_tensions` is empty.
3. `new_claims` is empty.
4. No entry in `responses` uses `refute` or `challenge`.

Otherwise, if `--max-rounds 3` (the default), Round 3 executes and terminates the debate.

## Sandbox and Tool Boundaries

| Mode | Astra (`codex exec`) | Opus (`claude -p`) |
|---|---|---|
| Repo-grounded (default inside a Git repo) | `--ephemeral --sandbox read-only -C <repo_root>`, hooks/MCP/plugins/browser/multi-agent/web-search disabled | `--no-session-persistence --permission-mode plan --safe-mode --tools "Read,Grep,Glob" --strict-mcp-config --mcp-config '{"mcpServers":{}}'` |
| Isolated (`--no-repo` or outside Git) | Same as above in a fresh temp Git dir, plus `--disable shell_tool --disable unified_exec` | Same as above in a fresh temp Git dir, with `--tools ""` |

Both runners pin `--effort` (`xhigh` by default; `CLAUDE_CODE_EFFORT_LEVEL` for Claude and `-c model_reasoning_effort=...` for Codex) and fail explicitly on non-zero exit, timeout, missing result, permission denial, or schema validation failure. Neither silently falls back to the other model or to the host session.

## Optional Blind Gemini Judge (`--judge gemini`)

When `--judge gemini` is passed, `scripts/debate_runner.py` invokes `agy` with:

- Model: `gemini-4-neon-high` (`--effort high`), `--sandbox`, `--disable-slash-commands`, `stream-json` input/output, and isolated temporary working directory.
- Input: `brief.md` plus the anonymized final Blackboard (`Participant A` / `Participant B` only, with no vendor or model labels).
- Validation: requires exactly one `init` event matching `gemini-4-neon-high`, zero tool-call events, one `SUCCESS` `result` event, no print-timeout stderr marker, and a single strict JSON object matching `assets/judge.schema.json` (trailing prose is rejected). Because `agy` currently lacks a `--tools ""` flag, tool prevention relies on `--sandbox`, an empty temporary working directory, explicit no-tool instructions, and post-run rejection of any tool event.
- If `agy` fails or is unavailable, the script fails clearly rather than silently omitting the requested judge (the completed debate rounds remain saved under `out_dir`).
