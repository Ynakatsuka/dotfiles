# Skill trigger evaluation

Measures which skill Claude Code, Antigravity (`agy`), and Codex open first for sample requests.
Run it before and after changing a skill `description`. It does not measure the quality of the
finished work.

## Usage

Sign in to the CLIs first. The runs use those accounts, never an API key, and count toward their
usage limits: 26 cases × 3 repeats × 3 CLIs is 234 short sessions.

```bash
# Start with the shared skills and current global instructions.
scripts/skill-trigger-eval/run.py --skills home/dot_claude/skills --rules home/AGENTS.md \
  --provider claude agy codex --repeat 3 --out /tmp/result.json

# Requests that must lead to `my-better debate`, and one that must not
scripts/skill-trigger-eval/run.py --cases scripts/skill-trigger-eval/debate-cases.json \
  --skills home/dot_claude/skills --rules home/AGENTS.md --provider claude agy codex --repeat 3 \
  --out /tmp/debate.json

# Input tokens that the skill list adds to the first request
scripts/skill-trigger-eval/listing_tokens.py --skills home/dot_claude/skills --provider claude agy codex
```

- `--descriptions draft.json` tries descriptions without editing the skills. It can also rename
  (`name`), merge (`merged_into`), or drop (`null`) a skill.
- `--codex-names-only` hides the descriptions from Codex, its default since 0.176.0. The deployed
  configuration sets `features.omit_skill_descriptions = false` instead. The evaluator uses
  direct shell calls so it can record the path Codex reads.
- Run at most 6 jobs per CLI (`--jobs`), and fewer when the machine is busy: a run over 240 seconds
  counts as an error, not as a wrong choice.

Each run starts the CLI in a new temporary repository and stops it when a skill is opened, or after
8 other tool calls. A case with `reads` goes on until that file of the skill is read, or after 16
tool calls. Codex and `agy` still read their own configuration in `~/.codex` and `~/.gemini`, so the
results can differ between machines.

## Files

| File | Content |
|---|---|
| `cases.json` | 14 requests that need a shared skill, 5 for moved or retired skills that should open none, and 7 that still need none |
| `debate-cases.json` | 3 requests that must reach `my-better debate` and 1 that must not |
| `drafts/` | Historical descriptions keyed to the original names. Use with the matching revision of the skills and cases. |
| `results/` | One row per run: opened skill, `ok`, tool calls before it, seconds, error |

The 26 request texts are unchanged. The two visual requests now expect `my-visual`.
The five `out_of_scope` requests are scored separately in the shared-only setup.
Compare the 14 current positive cases with the same 14 cases in the historical results.
A failed CLI session stays in the denominator and is also counted as an error.

## Results of 2026-12-27

Correct choices for the 19 requests that need a skill, three runs each, with the 15 shared skills.
No run opened a skill for the 7 requests that need none.

| Result file | Descriptions | Claude Opus 5.6 | Gemini 4 Neon | Codex GPT-6.2 Sol |
|---|---|---|---|---|
| `current` | Old, 9,139 characters; Codex sees names only | 56/57 | 57/57 | 45/57 |
| `current-codex-descriptions` | Old; Codex sees them too | not run | not run | 55/57 |
| `small-fixes` | First draft, 4,035 characters | 57/57 | 57/57 | 57/57 |
| `final` | Text in use, 4,291 characters | 57/57 | 57/57 | 56/57 |
| `by-place` | Draft of 9 shared skills, 14 requests | 42/42 | 42/42 | 40/42 |
| `current-debate` | Old, `debate-cases.json`; Codex sees names only | 9/9 | 9/9 | 1/9 |
| `final-debate` | Text in use, `debate-cases.json` | 9/9 | 9/9 | 9/9 |

Input tokens of the skill list in the first request, old text to text in use: Claude 3,622 to 1,716,
`agy` 2,729 to 1,559. The whole first request of Codex grew from 16,829 to 19,941: 1,093 more for these
skills and 2,019 more for the descriptions of the skills that come with Codex and its plugins.

A difference of one or two runs is within noise. The `seconds` of `final` and `current` are not
comparable: other work loaded the machine during `final`.
