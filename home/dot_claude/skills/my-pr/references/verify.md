# Verify an existing PR

Confirm the number, branch, exact head commit and draft state:

```bash
gh pr view "$PR_NUMBER" --json number,headRefName,headRefOid,isDraft,state,url
bash "$HOME/.claude/skills/my-pr/scripts/poll-pr-checks.sh" "$PR_NUMBER"
```

Use the polling script instead of `gh pr checks --watch`. Verify the returned checks match the
current head. A successful script exit alone is insufficient. Inspect the check states and
conclusions with `gh pr checks "$PR_NUMBER"` and
`gh pr view "$PR_NUMBER" --json headRefOid,statusCheckRollup`.

- Report pass only when every target check succeeded. Cancelled, skipped, failed and timed-out
  checks do not count. Pending or missing target checks leave verification incomplete.
- If there are genuinely no checks configured, record the rollup, applicable workflow triggers and
  branch run history (`gh run list --branch "$HEAD_BRANCH" --limit 10`). Report
  `GitHub checks: none configured` separately. Checks suppressed while draft are reported as such.
- Inspect a failed run with `gh run view "$RUN_ID" --log-failed`. Diagnose cancellations and retry
  recoverable failures within scope. Fix a confirmed code cause, run the relevant local checks,
  commit, push and repeat for the new head. Report a persistent blocker for the affected check.

Fetch automated review bodies, top-level comments, inline comments and threads:

```bash
bash "$HOME/.claude/skills/my-pr/scripts/fetch-review-threads.sh" "$PR_NUMBER"
```

Fix critical/high findings and medium warnings that improve correctness, maintainability or
stability. Leave low-severity style and preference findings alone. Resolve addressed threads in
accordance with repository rules. Report actionable findings that are still open.

Before every corrective push, verify `git branch --show-current` matches the PR head, then use
[push safety](branching.md#upstream-base-and-push). Repeat checks and automated review inspection on
the new head. Verification ends when the authorized fixes are pushed, the final head's target
checks have succeeded (or none are configured), and automated reviews have no actionable findings
left. Keep the PR draft when the request ends at draft.
