---
name: my-better
description: >-
  Rebuilds a hard decision from its goal, verified facts, and cheap tests. Use for large designs,
  implementation plans, and technology choices that are costly to reverse, and when the same task
  stays stuck (「頭打ち」「次の手がない」「迷っている」). `debate` has two models argue: use it when asked
  (「2モデルで議論」), and without being asked before showing a machine learning plan that needs several
  GPU hours or when a score has plateaued with no next idea. Not for small experiments, ordinary
  design or implementation, plain research, or finding a bug's cause (my-diagnose).
compatibility: >-
  `debate` requires `python3` and the `codex` and `claude` CLIs; its optional Gemini judge requires
  `agy`. The default command needs none of them.
---

# Better

## Choose the workflow

- If the requested deliverable is a rewritten prompt or brief, return it and stop. Otherwise,
  sharpen the brief and finish the authorized task, including when the task names this skill.
  If invoked alone or with feedback on completed work, use that work and feedback as the task.
- When the user asks for `debate`, run it. Otherwise, use it automatically once for a machine learning
  plan that needs several GPU hours or more, local or cloud. Run it on the draft before showing the
  plan, without a separate premises review or approval for the debate. Also run it once when
  performance has plateaued and no next idea remains after checking the premises and testing a
  promising assumption. Skip automatic debate for small experiments, fixed reruns, and plans already
  debated, including revisions that keep the goal and main approach or a plan from a plateau debate.
- For other costly-to-reverse decisions still contested after checking the premises, propose a debate
  and run it only with consent. For any debate, read [debate.md](references/debate.md). Keep secrets,
  personal information, and customer data out of the brief and the material the participants can read.

## Sharpen the brief and finish

For a stalled or hard-to-reverse decision, or a convention with no clear reason, state the goal
without naming a solution. Separate facts checked in primary material from assumptions and habits.
Build at least two viable options from the facts. Test the assumption that most affects the choice
with the cheapest discriminating check before committing.

Keep the brief to a few lines with the original goal and feedback, what an expert would add within
scope, the primary material and methods to use, and the independent check that will verify the work.
Run that check before reporting. If it is blocked, say why and what would verify the result.

Continue within the authorized scope. Ask once for any scope expansion, irreversible action, missing
permission, or decision that belongs to the user. Include a proposed debate in that question. Run an
automatic debate before presenting the revised plan. Include what changed, remaining objections,
and elapsed time. Debate approval covers the discussion itself. Start an experiment only when its
execution is authorized.

For comparisons, follow
`$HOME/.local/share/homeport-writing/references/fair-comparison.md`.

Adapted from [joshp123's Better skill](https://gist.github.com/joshp123/a1443d30fa1b7c577e74882895cea61b)
and [BookNote's first-principles diagram](https://x.com/booknoteapp/status/2132830542512943392).
