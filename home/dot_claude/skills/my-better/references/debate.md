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

For optional modes, participant tools and convergence, read [protocol.md](protocol.md).
Wait for the command to finish, allowing at least 20 minutes per round, or use a background
process and wait for its result. On failure, report the exact error and stderr log path. For a
model or effort rejection, check the CLI version and supported models. Keep the failure visible
instead of substituting a model. On automatic failure, report the plan with the blocker and
skip retries.

## Deliver

Read the `report_path` and `manifest_path` from stdout. Summarize agreement, disagreements and
the primary evidence on both sides, conditions that would change the decision, and unresolved
objections or risks. Include the Gemini verdict only if it ran. Give elapsed minutes, rounds, and
the report and run directory links or paths.

For an automatic run, revise the plan and show what changed and why, what would confirm the
remaining objections, and the discussion time alongside the plan's GPU hours. Debate produces a
decision or plan. Keep implementation and experiment execution outside the debate run.
