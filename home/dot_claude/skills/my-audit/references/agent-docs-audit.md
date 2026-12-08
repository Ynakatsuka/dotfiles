# Agent-facing docs audit

Audit every piece of unstructured text written for agents (AGENTS.md, CLAUDE.md, skills, editor rules, architecture and spec Markdown), replace what can be checked by code, types, lint, or tests, and show with evidence which remaining text earns its place in the context window.

## 1. Inventory and classify

List every document, rule, and skill file with its byte size. Treat one bullet, numbered step, table row, or paragraph as one statement and classify each:

| Class | Meaning | Action |
|---|---|---|
| paraphrase | Restates code, a script's usage, a schema, config, or a type | Delete; cite the source of truth |
| enforceable | A machine can check it (lint, test, hook, validator, exit code, CI) | Cite the existing check and delete, or name the new check (file and assertion), convert, then delete |
| judgment | Needs agent judgment | `keep` if short and non-obvious; `trim` to at most half the bytes; `drop` if a strong model would do it anyway or another file already says it |

Also tag `stale` when a statement names something that no longer exists (verify with `rg` or `fd`). Be strict: `keep` only text whose removal would plausibly make a strong model do worse. Judge always-loaded frontmatter `description` fields separately, as triggers.

For a large repository, give read-only subagents disjoint file groups. Each writes JSON Lines, one object per statement, plus a per-file summary (total bytes, bytes per class, removable bytes, top three conversions):

```json
{"file": "...", "lines": "12-14", "bytes": 230, "class": "enforceable", "action": "convert",
 "existing_check": null, "new_check": "...", "source_of_truth": null, "stale": false, "note": "..."}
```

## 2. Reduce and enforce

- Implement the new checks in CI, lint, or tests first, centrally, then delete the text they replace.
- Apply deletes, drops, trims, and stale fixes. Each worker edits only its assigned files, fixes dangling numbering and cross-references, keeps trigger phrases and Do-NOT boundaries in descriptions, and creates no new files.
- Reduce root instructions to what automated checks cannot catch.
- Record bytes before and after per file, and run the skill validator and repository checks.

## 3. Blind ablation before keeping the rest

Agent runs consume paid model usage: estimate the run count first and get approval when the environment requires it.

1. Pick one or two real tasks from the repository's history with objective scoring and stress tests, for example a past fix reverse-applied with its tests withheld.
2. Pre-register the reduction rule before any run and record a hash of the registration file. Example: drop the larger text set unless its median beats the smaller set's by at least 2 points on every task; drop it regardless if it loses by more than 2 on any task. List the units the tasks cannot test; they get no verdict.
3. Run three independent repetitions per condition from clean commits that differ only in the tested text, with the same settings, sandboxed home and client config, and no memory:
   - A: all current instructions and skills;
   - B: domain-specific instructions only;
   - C: a minimal root instruction only, with no skills or extra docs.
4. Audit transcripts for leakage: distinguish files actually opened from files merely present in the system prompt.
5. Grade blind: strip branch names, SHAs, and notes; give a judge model from a different family only the task, the base snapshot, the anonymized diff, and build or test output, and combine its score with hidden automated probe tests.

## 4. Report and act

Report the scorecard, documents and skills never opened in any run, and where extra text hurt or helped. Delete everything that fails the pre-registered rule. Turn recurring failure patterns into tests or lint, not new text.
