---
name: my-better
description: >-
  Rethink a task from first principles: restate the goal, separate facts from assumptions, rebuild
  options, cheaply test the riskiest assumption, and set methods and an independent check. Use
  without being asked when stuck or a metric has plateaued with no next idea (「頭打ち」「次の手が浮かばない」
  「行き詰まった」「打つ手がない」), torn between hard-to-reverse options (「AとBで迷っている」), asked why a convention
  exists (「なんでこうなってるんだっけ」「いつもこうしている」), a result is shallow (「浅い」「もっと深く」「物足りない」), or before
  open-ended research, analysis, design, or writing that needs expertise or evidence the request
  omits. Subcommand `debate`: Astra and Opus propose separately and cross-examine. Use it when
  asked (「astraとopusで議論」「codexとclaudeで議論」「2モデルで議論」「debateして」「クロス検証」) or before showing a machine
  learning plan that needs several GPU hours or more (「重い実験の計画」). Do NOT use for small choices,
  small experiments, routine edits, obvious fixes, lookups, fully specified tasks, bug causes
  (my-diagnose), UI mocks (my-mock), single-model delegation (my-agent), or PRs (my-pr).
compatibility: >-
  `debate` requires `python3` and the `codex` and `claude` CLIs; its optional Gemini judge requires
  `agy`. The default command needs none of them.
---

> Adapted from joshp123's `/better` skill
> (https://gist.github.com/joshp123/a1443d30fa1b7c577e74882895cea61b).
> The premise steps follow BookNote's first-principles diagram
> (https://x.com/booknoteapp/status/2132830542512943392).

# Better

Ask for a deeper version of the task, not a bigger one.

## Choose the command

| Command | Use when | What happens |
|---|---|---|
| (default) | The goal, premises, or facts are unsettled, or the work is shallow | One model rethinks them and rebuilds the options |
| `debate` | Options or a plan already exist and need a challenge | Astra and Opus propose separately, then argue against each other |

Go from premises to `debate`, and only when it is needed. `debate` does not question premises.
Start it in these cases only:

- **Asked**: The user asks for a debate or names `debate`. Run it right away.
- **Automatic**: For machine learning experiments, run it once without asking, in either case:
  - **Heavy plan**: The plan needs several GPU hours or more in total, local or cloud. Run it after
    drafting the plan and before showing it, without questioning the premises first.
  - **Plateau**: The score has stopped improving and no next idea is left. Question the premises
    first, including the cheap test, then run it unless that already resolved the plateau.
- **Proposed**: For any other decision that is costly to reverse and still contested after
  questioning the premises, propose it and run it only after approval.

Small experiments, reruns of a fixed procedure, and plans already debated need no debate unless the
user asks. A plan that comes out of a plateau debate, or a debated plan revised without changing its
goal or main approach, counts as already debated.

To propose or run a debate, read `references/debate.md` and follow it. The rest of this file is the
default command.

## Choose the mode

- **Prompt rewrite**: The user explicitly invoked this skill with a prompt or task that has not
  started. Answer the questions, give the rewritten prompt, and stop. Do not carry it out.
- **Redo**: The user explicitly invoked this skill alone or with feedback on work already done in
  this conversation. The task is that work, and the feedback is part of it.
- **Automatic**: The skill was selected without explicit invocation because the task is hard,
  stuck, at a hard-to-reverse fork, or follows a habit nobody can explain. Keep the answers and
  the brief to a few lines so the user can redirect early.

## Question the premises

Do this when progress is stuck, a decision is hard to reverse, or a convention has no stated
reason. Skip it for small everyday decisions and for hard tasks that are merely unstarted.

1. **Goal**: State the problem in one sentence, then restate the real goal in words that name no
   solution. The user wants a hole, not a drill.
2. **Beliefs**: List what is believed about the problem, one line each, including constraints
   and "we always do it this way".
3. **Facts or assumptions**: For each belief, ask how it is known to be true, where it came from,
   who benefits if it is believed, what would show it wrong, and what to do if it were false.
   Count as fact only what was checked directly in code, data, a run, or a primary source.
4. **Habit**: Compare the current approach with the smallest one that reaches the goal. Mark the
   parts kept only out of habit.
5. **Rebuild**: From the facts alone, rebuild at least two options toward the goal.
6. **Test**: Before committing, test the assumption the chosen option relies on most, in the
   smallest and cheapest way available.

## Answer the questions

Answer each for this specific task, in a few lines:

1. **Practice**: What would a top practitioner in this field do here that the request does not ask
   for?
2. **Raw material**: What raw source would they start from instead of material already digested
   for the user, such as code, logs, data, primary documents, or the running system? Include the
   facts verified above.
3. **Methods**: Which specific methods and tools would they use?
4. **Independent check**: What, other than the agent's or the user's judgment, would show the
   result is right, such as a test, measurement, reproduction, or primary source? Include the
   premise test above.

Then write the deepened brief: the original request and any feedback, sharpened by these answers
and, when premises were questioned, by the goal and the chosen option.

## Decide whether to pause

In Redo and Automatic modes, show the brief and wait for the user's go-ahead when it changes the
goal, adds deliverables or affected systems, picks between options the user must own, or needs a
decision, money, or access only the user can give. Better sources, methods, checks, and cheap
premise tests for the same deliverable do not need approval; continue without asking. Put a proposed
debate in the same question as the go-ahead. Run an automatic debate before asking, then ask once
with the revised plan. Prompt rewrite mode never starts a debate. Do not ask about anything the
request or an earlier approval already covers.

## Do the work

Start from the raw material in answer 2 and use the methods in answer 3. Before reporting, run the
check in answer 4 and state what it showed. If the check cannot be run, name what blocked it and
what would run it; do not report the result as verified. When the report compares options or
results, follow `$HOME/.claude/skills/my-decision-note/references/fair-comparison.md`.
