# Review the complete PR diff

## Artifact and scope gate

Use the repo-local artifact and the exact `artifact.env` printed during preparation. Source it
in each call. Read `MY_PR_SCOPE_SUMMARY` before using `MY_PR_REVIEW_DIFF`. Report its branch scope
and staged/unstaged changes.

| `MY_PR_SCOPE_GATE` | Proceed when |
|---|---|
| `ok` | The artifact matches the request. |
| `large` | The user already confirmed this whole branch/diff. Ask only if approval is missing. |
| `untracked` | Classify the paths. Stage or use `git add -N` for task files in writable modes, then regenerate. For read-only review, leave the index alone and scope the review to the tracked PR diff if that is the request. Explicitly exclude unrelated paths. |
| `large+untracked` | Both conditions above are resolved. |

When `MY_PR_CONTEXT_STATE=found`, read `MY_PR_CONTEXT` before the diff. Use the PR body, linked
issues, comments, reviews and inline discussions to check intent and constraints. Reopen a resolved
point only if the diff still violates the decision. When there is no existing PR, state that and
mark findings that depend on unverified intent. A missing or unreadable artifact is incomplete.

## Reviewer selection and launch

Use Codex correctness (C) alone for a small, low-risk change. Add Codex simplify (A) and Claude
correctness (B) for public contracts, auth, secrets, migrations, approved large scope, material
cross-component or correctness uncertainty, an explicit multi-reviewer request, or a diff that
requires chunking. Chunk at more than 10,000 lines, more than 196,608 bytes, or when the full diff
would exceed the reader's limits. Read [multiple reviewers](review-multi.md) for A/B/C. Record the
chosen set and reason in the artifact's `state.md`.

Use `prepare-review-prompts.sh` with the explicit state file. The role templates are bundled as
[correctness](../assets/review-prompts/correctness.md) and [simplify](../assets/review-prompts/simplify.md).
Pass a file containing any additional requested focus as the optional second argument. Keep that
file in the artifact directory. Use the generated prompts without rewriting or reading back their
contents.

For C alone, check that the runner and Codex CLI are available and launch:

```bash
source "/absolute/path/to/artifact.env"
bash "$HOME/.claude/skills/my-pr/scripts/run-codex-review.sh" \
  reviewer-c full 1 "$MY_PR_CORRECTNESS_PROMPT" "$MY_PR_CONTEXT" "$MY_PR_REVIEW_DIFF"
```

Allow up to 600,000 ms or keep the background process alive until it exits. The runner supplies the
complete context and diff on stdin, isolates the read-only reviewer, pins its model and medium
effort, and validates the structured result and input receipt. Use only the printed result path.
Do not invoke a general agent delegate, replace the runner, or fall back to current file state.
Wait for every selected reviewer/chunk. On a recoverable launch dependency, fix it before proceeding.
Retry a clearly transient failure with the same configured runner within the approved scope.
If any required input, run or receipt remains invalid, return `REVIEW_INCOMPLETE` and withhold
fixes and submission unless the user authorizes degraded evidence. The only built-in exception is the
format-only B skip in [multiple reviewers](review-multi.md).

If execution must pause after the current response, put reviewer names, exact output paths,
status, next action and any degraded-path approval in `<artifact-dir>/state.md`. Register a
background monitor when available. Otherwise wait or report `REVIEW_INCOMPLETE`.

## Integrate and verify findings

Deduplicate. Check approach fit against intent, existing extension points, affected callers,
clients and pipelines. Before classifying every possible Required or critical/high finding, read
the cited lines and relevant callers, tests or config using bounded reads. A refuted finding is
Not needed. An unresolved claim is Recommended unless the diff alone establishes the defect.
This step is read-only and does not run repros/tests, launch another review, or expand the diff scope.

| Action | Criteria |
|---|---|
| Required | Confirmed unmet requirement, bug, security/data-loss/contract/operational or performance regression, downstream break, test gap hiding changed behavior, or safe Required simplification. |
| Recommended | Uncertain issue, design/contract/operational change needing approval, optional simplification, or approval-worthy test expansion. |
| Not needed | Style, preference, false positive, or outside scope. |

Give every finding a severity (`critical`, `high`, `medium`, `low`), determining it from verified
impact if missing. In that case add `Severity source: integration-inferred`. Sort each action
group by severity. For Required (`R1`, `R2`, …) and Recommended (`A1`, `A2`, …), include
`file:line`, problem and impact, evidence, concrete action including intended result, and source
(`simplify`, `Claude`, `Codex`, or `multiple`). For Required add `Checked` with locations and
outcome. Keep each finding actionable in 3–5 concise lines. Count Not needed and mention an
individual exclusion only if its explanation prevents confusion.

## Result

Start with the verdict. Use the PR number, title, URL, state/draft and branches from
`MY_PR_METADATA`. If absent, use the known branches and mark PR fields unavailable. Give purpose,
main change, main risk, and a `Good points` section with concrete evidence, or `none identified`.
Report execution coverage separately from the code decision. Include the chosen reviewers, reviewed
and changed file counts, skip reasons, finding counts and focused verification after fixes when relevant.

| Input coverage and code assessment | First line |
|---|---|
| Any required artifact, reviewer or chunk missing or failed | `# ⚠️ REVIEW INCOMPLETE — no verdict` |
| Complete, with Required findings (`CHANGES_REQUIRED`) | `# 🔴 CHANGES REQUIRED — Required <count>` |
| Complete, with Recommended findings only (`NEEDS_DECISION`) | `# ✅ LGTM — Recommended <count> to consider` |
| Complete, no Required or Recommended (`NO_ACTION`) | `# ✅ LGTM` |

For incomplete review, give identity and known scope, mark strengths and code assessment
unavailable, list exact missing/failed inputs and next action, and withhold findings and approval.
Use `COMPLETE_WITH_SKIPS` for the format-only B exception or any oversized-file skip. Append
` (<count> inputs not reviewed)` to the verdict and disclose each skip. Use `COMPLETE` otherwise.
Unselected reviewers are not skips. Omit empty findings sections.
