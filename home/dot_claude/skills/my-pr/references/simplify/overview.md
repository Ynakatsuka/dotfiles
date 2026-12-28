# Apply behavior-preserving simplifications

Use the repo-local `MY_PR_REVIEW_DIFF` and read `MY_PR_CONTEXT` when available. If the artifact
cannot be read, resolve the failure before continuing. Limit edits to task/PR paths
and inspect both staged and unstaged changes. Read nearby design rules and tests only when needed
to settle intent. For reviewer A use [the multiple-reviewer runner](../review-multi.md).

In apply mode use the configured Codex model and medium effort:

```bash
codex exec -c 'model_reasoning_effort="medium"' "<PROMPT>" </dev/null
```

In the prompt give the approved paths, explicit artifact paths, and the rules below. Ask it to
apply only Required items, verify them and return the actual changes, skipped proposals and test
results. Use full effort or a different executor only if explicitly requested. If a diff exceeds
the [chunking thresholds](../review.md#reviewer-selection-and-launch), use file-boundary chunks and
report any skipped oversized file. Prefer one full-diff run otherwise.

| Finding | Action |
|---|---|
| Required | Preserve behavior and contracts while removing duplication, dead code, needless state/wrappers, or error masking. Reuse a helper only when it clarifies ownership or removes duplication. |
| Recommended | Leave for approval: changes to API, schema, CLI/config, persistence, error semantics, dependencies, module boundaries, large structure/tests, or performance rewrites. |
| Not needed | Leave style preferences, clever one-liners, and less readable rewrites alone. |

Never introduce a silent retry, default substitution, broad catch, mock/stub continuation or other
error-hiding fallback. Preserve distinctions such as valid falsy values in Python/JavaScript and
precise error exits in shell. Keep shell expansions quoted unless splitting is intentional and
avoid broad glob deletion. In typed code preserve explicit states and contracts instead of widening
types or weakening tests.

Return at most five Required and five Recommended findings per run/chunk. Give each severity,
confidence, evidence/impact, intended state and action in three to five concise lines. Run the
closest documented verification without inventing new checks or weakening tests. Also run
`git diff --check` and `git diff --stat`. Report missing verification commands or executor
failure explicitly. Do not silently switch executors.
