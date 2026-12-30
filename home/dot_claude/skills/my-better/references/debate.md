# Debate a decision

Follow the start conditions in `SKILL.md`. Resolve missing constraints that would invalidate the
discussion. Before proposing a discretionary run, give the decision,
competing options, expected several-minute runtime, and planned mode, repository access, and judge.
Wait for approval if it is still needed. For an automatic run, announce it in one line and use default
options except for `--no-repo` when needed. Facilitate the read-only exchange between Astra and Opus
without acting as either participant.

## Run

Create a fresh private directory outside the repository. Write a neutral `brief.md` with the
decision, hard constraints and non-goals, candidate options, evaluation criteria, and relevant file
paths or symbols. For automatic runs include the draft or past results, scores, GPU hours, and
validation method. Use schema, counts, or aggregate metrics in place of sensitive rows or values.
When the repository contains secrets, personal information, or customer data, use `--no-repo` and
include the safe facts in the brief itself.

From the project working directory, substitute the actual skill directory for `<skill-root>` and
the fresh directory holding the brief for `<run-dir>`:

```bash
python3 -B "<skill-root>/scripts/debate_runner.py" \
  --brief "<run-dir>/brief.md" --out-dir "<run-dir>"
```

For default execution, including `--no-repo`, the command and instructions here are sufficient.
Read [protocol.md](protocol.md) when configuring an optional mode or investigating a tool or
convergence problem. Wait for the runner's completion, allowing at least 20 minutes per round.
If it runs in the background, wait on the process itself and leave intermediate files alone.
On failure, report the exact error and stderr log path. For a
model or effort rejection, check the CLI version and supported models. Keep the failure visible
instead of substituting a model. On automatic failure, report the plan with the blocker and
skip retries.

## Deliver

Use `report_path` from stdout. Read Final Stances, Remaining Tensions, Flip Conditions and Minority
Reports first. Read only the specific passages needed to substantiate a material claim. Read
`elapsed_seconds` from `manifest_path` and use the round count from stdout. Summarize agreement,
disagreements, primary evidence, decision conditions and unresolved risks. Include the Gemini
verdict if it ran, plus elapsed minutes, rounds, and the report and run directory paths.

For an automatic run, revise the plan and show what changed and why, what would confirm the
remaining objections, and the discussion time alongside the plan's GPU hours. Debate produces a
decision or plan. Keep implementation and experiment execution outside the debate run.
