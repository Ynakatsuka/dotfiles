---
name: my-debate
description: >-
  Run a structured multi-round debate between OpenAI Astra (xhigh) and Claude
  Opus (xhigh) — blind independent proposals followed by typed cross-examination
  and Flip Conditions — to stress-test hard, high-stakes decisions. Use
  immediately when the user asks to debate or cross-examine with Astra/Codex and
  Opus/Claude (e.g., "astraとopusで議論", "codexとclaudeで議論", "2モデルで議論",
  "debateして", "クロス検証").
  Also load proactively to propose a debate (never launch without user approval)
  when a hard, costly-to-reverse decision still has conflicting credible options
  after premises and constraints are framed (including handoff from my-better).
  Do NOT use for routine edits, obvious single-path fixes, single-model
  delegation (my-agent), first-principles premise questioning or deepening one
  deliverable before options are ready for cross-examination (my-better), PR
  diff reviews (my-pr), or empirical bug diagnosis (my-diagnose).
compatibility: >-
  Requires `python3`, `codex` CLI (with `gpt-6.3-astra` and `xhigh` effort), and
  `claude` CLI (with `opus` alias and `xhigh` effort). Optional `--judge gemini`
  requires `agy` CLI with `gemini-4-neon-high`.
---

# Astra × Opus Structured Debate

Orchestrate an independent, read-only debate between **OpenAI Astra (`xhigh`)** and **Claude Opus (`xhigh`)**. The current session acts strictly as facilitator (brief author and synthesizer) — never play one of the debaters yourself.

Read `references/protocol.md` when configuring `--mode redteam`, `--judge gemini`, or inspecting convergence and sandbox rules.

## 1. Choose Entry Mode

- **Explicit request**: The user directly asked for an Astra × Opus debate or invoked this skill. Proceed to Step 2 and run the debate unless a missing hard constraint would invalidate the run.
- **Proactive proposal** (loaded passively on a hard, high-stakes fork): **Do not run `scripts/debate_runner.py` yet.** Both models run at `xhigh` effort and take several minutes. Present a concise proposal (3–5 lines) and ask whether to proceed:
  - Topic and the main competing options or tensions
  - Planned setup: Astra (`xhigh`) × Opus (`xhigh`), 2 rounds (Round 3 only if unresolved), read-only repo access (or `--no-repo`), optional `redteam` mode or `--judge gemini`
  - Run only after the user approves. An approval already given in this task, including one in
    `my-better`'s question, counts; do not ask again.

## 2. Write a Self-Contained Brief

Write `brief.md` inside a fresh temp directory (e.g., `mktemp -d "${TMPDIR:-/tmp}/my-debate.XXXXXX"`). Both models receive this exact file in Round 1.

Include only concrete, neutral facts — do not bias either model toward your preferred answer:

- **Question / Decision**: What must be decided and why it is hard.
- **Context and Constraints**: Hard requirements, non-goals, performance/cost/compatibility bounds.
- **Candidate Options (if any)**: List known options neutrally, or state that the field is open.
- **Evaluation Criteria**: What makes one choice better than another.
- **Relevant Files / Symbols** (when inside a Git repo): Paths the debaters should inspect first.

## 3. Run the Orchestrator

Invoke `scripts/debate_runner.py` with `python3 -B` so no bytecode is written under the skill directory. Replace `<skill-root>` with the directory containing this `SKILL.md`.

```bash
python3 -B "<skill-root>/scripts/debate_runner.py" \
  --brief "/tmp/my-debate.XXXXXX/brief.md" \
  --out-dir "/tmp/my-debate.XXXXXX"
```

Common options:

- `--mode redteam [--proposer opus|astra]`: Stress-test an existing proposal instead of open symmetric debate.
- `--judge gemini`: Run a blind third-family synthesis via Antigravity (`gemini-4-neon-high`) on anonymized outputs.
- `--no-repo`: Force tool-less isolated execution even inside a Git repository.
- `--max-rounds 2`: Cap strictly at 2 rounds (default is `3`, which auto-stops at Round 2 on convergence).
- `--effort high`: Lower effort only when the user explicitly asks for a faster run (default is `xhigh`).

### Execution Rules

- `xhigh` rounds can take several minutes each. Run the command in the background (or with a timeout of at least 20 minutes per round) and wait for completion instead of polling in a tight loop.
- Do not silently fall back if either `codex` or `claude` fails, times out, lacks auth/quota, or rejects `gpt-6.3-astra` / `xhigh`. Report the exact error and stderr log path from `out_dir` (if `codex` rejects `gpt-6.3-astra` or `xhigh`, suggest checking the CLI version with `my-update-models`).

## 4. Present the Decision Packet

`scripts/debate_runner.py` prints a compact JSON summary on stdout containing `report_path` and `manifest_path`. Read `report.md` (bounded read if large) and present a concise, self-contained decision packet to the user:

1. **Conclusion Summary**: Where Astra and Opus converged, and what remains genuinely contested.
2. **Comparison by Topic**: Key claims and primary evidence (`file:line`, failure scenarios, trade-offs) from Astra vs. Opus.
3. **Flip Conditions**: Concrete decision rules ("Choose Astra's approach if X; choose Opus's approach if Y").
4. **Minority Report & Residual Risks**: Unresolved objections or edge cases that survive even under the leading option.
5. **Blind Gemini Verdict** (only when `--judge gemini` ran): Unblinded summary of Gemini's independent evaluation.
6. **Artifacts**: Link or path to `report.md` and `out_dir` for full round-by-round inspection.

Do not implement code changes or modify repository files as part of this skill; stop after delivering the decision packet so the user can decide the next step.
