---
name: my-audit
description: >-
  Reads a whole project, reports what is broken, inconsistent, or no longer needed with evidence,
  and fixes only what is certain. Use for 「全体監査」「棚卸し」「全体を見直して」, for an audit of post-quantum
  cryptography (「耐量子」), security logs, agent instructions, or CI checks against past bugs, and for
  follow-ups such as 「レビュー物も全て修正」. Not for one PR (my-pr), one bug (my-diagnose), or model updates
  (my-update-models).
compatibility: >-
  Registers the report as a page when Homeport's `get_report_guide` and `register_artifact` (from
  the ccv-user-question MCP server) are available; otherwise reports in chat.
---

# Audit

## Choose the scope

For a targeted audit, open the matching reference. Use its scope, access limits, and report fields.
The preparation, delivery, and follow-up instructions here still apply where relevant.

| Request | Read |
| --- | --- |
| Post-quantum cryptography inventory or migration plan | [pqc-inventory.md](references/pqc-inventory.md) |
| Agent instructions, skills, and rules | [agent-docs-audit.md](references/agent-docs-audit.md) |
| Security logs for servers or public domains | [security-log-audit.md](references/security-log-audit.md) |
| CI checks for past regressions | [regression-guardrails.md](references/regression-guardrails.md) |

For a requested follow-up on an existing review list, read [review-follow-up.md](references/review-follow-up.md).
During the audit itself, put questions and decisions on the review list and keep working.

## Audit the repository

1. Read project instructions and verification commands in `AGENTS.md`, `CLAUDE.md`, and `README*`
   where present. Use `git ls-files` to inventory targets
   and `git status --short` to identify existing edits. Protect files with existing changes from
   editing, staging, and reverting. Audit on the current branch. Commit or push only if requested.
   Record the baseline checks before editing and include existing failures in the report.
2. Inspect for broken behavior, inconsistencies, inefficiency, and unneeded code or configuration.
   Every finding needs a location and evidence from checks, references, or history. For a large
   repository, use disjoint read-only subagents when permitted. Deduplicate and verify their findings.
3. Within the requested scope, fix confirmed issues with local, reversible changes. Preserve public
   contracts (APIs, CLI behavior, configuration and shared names). Check the boundaries of the defect
   and nearby behavior before and after. Fix inputs with the same confirmed cause and a clear expected
   result. Preserve behavior outside that defect. Put unauthorized or uncertain changes on the review list.
   Check each fix before starting the next. Revert your fix and list it if it causes a failure or
   the relevant checks cannot establish it is safe. Also list uncertain items, production dependency
   changes, changes to existing fallbacks, irreversible deletions, and external writes.

## Deliver the report

Write in Japanese, even when there are no fixes. Include the baseline and counts, then urgent or
decision-dependent items if any, fixes with locations and check results, the review list with each
item's identifier, category, area, location, evidence, recommendation and risk, and coverage limits.

If `get_report_guide` is available and the audit found something, follow `my-report` with the
`audit` kind:

- Give the whole review list as the report's findings, and name the ones to read first in the
  opening chapter. If every item was fixed, list the fixed items there and mark them 修正済み.
  State an open decision as a finding with its recommendation and risk, not as a question.
- Give the other sections as chapters: counts by area and category, fixes with locations and check
  results (omit when nothing was fixed), and the baseline checks with coverage limits. As what got
  worse, report checks that fail or got slower and values below an earlier record; if there are
  none, say what was checked.
- Save it as `.ccv/artifacts/audit-<repo>-<YYYYMMDD>.json` unless the selected mode names another
  file. Register it as `<repo or audited part> 監査 YYYY-MM-DD` and reply with the counts, the items
  that need attention, and the link in about three lines.

If `get_report_guide` is unavailable, or the audit found nothing, report the same sections in chat
with a Markdown table for the review list, and leave no report file in the repository.
