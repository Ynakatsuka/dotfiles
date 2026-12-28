# Agent-facing docs audit

Inventory instructions for agents, including AGENTS.md, CLAUDE.md, skills, editor rules, architecture
and specs. Record file sizes and classify each directive, table row, or paragraph by line and bytes:

| Kind | Action |
| --- | --- |
| Restates code, a schema, config, types, or script usage | Cite the source and remove the paraphrase. |
| Machine-checkable | Name the existing check, or implement a central check before removing the text. |
| Judgment | Keep short, non-obvious guidance. Aim to halve text that needs trimming. Drop advice a capable model handles or reads elsewhere. |
| Stale | Confirm the missing thing with rg or fd and update or remove the reference. |

Judge skill descriptions separately as discovery metadata and preserve their triggers and exclusions.
For a large project, assign disjoint files to read-only workers when permitted. Have each record
file, lines, bytes, classification, action, source or check, and stale status as JSON Lines, plus
per-file byte totals and the best candidates for automatic enforcement. Apply edits only to assigned
files, repair numbering and references, and keep new files limited to needed checks. Record before
and after sizes and run the skill validator and project checks.

## Test what the instructions contribute

Estimate paid model usage and get approval if required. Before running anything, choose one or two
real tasks with objective checks and record a hash of the scoring and removal rule. Identify
instructions those tasks cannot test. Run three independent repetitions per condition from clean
snapshots that differ only in instruction set: all instructions and skills, domain instructions only,
and a minimal root instruction. Keep settings, temporary home, and disabled memory identical.

Inspect transcripts for files actually opened and context leakage. Use hidden automated probes and
a judge from a different model family. Give it the request, base snapshot, anonymized diff, and
check output without branch names, commit identifiers, or variant notes. Report the scorecard,
instructions never opened, and where extra text helped or hurt. Apply the registered removal rule
and turn recurring failures into checks.
