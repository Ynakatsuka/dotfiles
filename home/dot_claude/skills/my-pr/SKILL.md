---
name: my-pr
description: >-
  Prepares, reviews, fixes, and checks a GitHub pull request. Use whenever the work ends in
  creating or updating a PR, and for reviewing one (「PR作成」「レビュー」「簡素化」). Subcommands: create,
  review (findings only), fix, simplify, verify. Not for replying to review comments or a quick
  look at an uncommitted diff.
---

# Pull request workflow

Use the request to select the mode. Run the authorized steps through their completion conditions.
Ask only when the next action exceeds that scope, is irreversible, or requires the user. An
unresolved check or missing input blocks only the dependent steps. Use the repository's rules for
authorization, branch protection, and validation.

| Request | Workflow |
|---|---|
| Create or update a PR (default) | Prepare → review → fix Required findings → validate and commit → push and create/update draft → verify |
| `create` | Prepare → apply behavior-preserving simplifications → validate and commit → push and create/update draft → verify |
| `review` | Prepare → review → report findings |
| `fix` | Prepare → review → fix Required findings → validate and commit |
| `simplify` | Prepare → apply behavior-preserving simplifications → validate and commit |
| `verify` | Verify an existing PR, including authorized fixes on its head branch |

Confirm an unrecognized explicit subcommand. Never mark a PR ready or merge it through this workflow.
Keep `.tmp/my-pr/` out of all commits. The orchestrator may write artifacts there. Reviewers do not
write files, including temporary notes. In `review`, leave source, index, branches and GitHub
untouched, and end with the review verdict and findings without running fix verification.

## Prepare

1. Run `git status --short --branch` and read [branch safety](references/branching.md). Protect
   unrelated changes. For a review of an existing PR, inspect its head without modifying the
   checkout. For fixes to an existing PR, work on the confirmed PR head branch.
2. Resolve bundled scripts and references relative to this skill. The dotfiles deployment uses
   `$HOME/.claude/skills/my-pr`; verify the deployed script you will run. Resolve the real base
   with the commands below. For an existing PR use its base and head from `gh pr view`; for a
   new PR use the requested base or the repository default. Never guess the base.
3. Prepare scope and context together in one shell call. Preserve the printed absolute
   `artifact.env` path and source that exact file in each call that needs it.

```bash
SKILL_DIR="$HOME/.claude/skills/my-pr"
BASE_BRANCH=$(gh repo view --json defaultBranchRef -q .defaultBranchRef.name) &&
BASE_REF="origin/$BASE_BRANCH" &&
git fetch origin "+refs/heads/${BASE_BRANCH}:refs/remotes/origin/${BASE_BRANCH}" &&
git rev-parse --verify "$BASE_REF^{commit}" >/dev/null &&
git diff "$BASE_REF"...HEAD --stat &&
git log "$BASE_REF"..HEAD --oneline &&
ARTIFACT_ENV=$(bash "$SKILL_DIR/scripts/prepare-review-artifacts.sh" "$BASE_REF") &&
bash "$SKILL_DIR/scripts/prepare-pr-context.sh" "$ARTIFACT_ENV" &&
source "$ARTIFACT_ENV" &&
cat "$MY_PR_SCOPE_SUMMARY" "$MY_PR_CONTEXT"
```

For a known base, use that branch in the first assignment to `BASE_BRANCH`. For
default/`review`/`fix`, also run `bash "$SKILL_DIR/scripts/prepare-review-prompts.sh" "$ARTIFACT_ENV"`
in the same call after context preparation. Resolve any failed command before using its output.
Report base-to-head scope as well as uncommitted changes. Pass the
[scope gate](references/review.md#artifact-and-scope-gate) before starting any quality or write step.

## Review and fix

- Default, `review`, and `fix`: use [review](references/review.md) to select the reviewers,
  verify coverage and integrate their findings. Load [multiple reviewers](references/review-multi.md)
  only if that path is selected. Wait for every selected reviewer and assigned chunk.
- `create` and `simplify`: use [simplify](references/simplify/overview.md) in apply mode. This uses the
  Codex CLI with its configured model at medium effort. `create` skips the separate correctness review.
- Default and `fix`: apply confirmed Required fixes only. Fix the cause of a proven bug or security
  issue within the approved contract. Bring changes to intended behavior, public APIs, schema, CLI,
  config, persistence or documented errors to the user. Validate the task-owned changes before
  committing. Keep Recommended findings and style preferences out of the fix.

## Draft and verify

Use [PR body and commands](references/pr-body.md) for evidence, push and draft creation or update.
Then use [verification](references/verify.md) for checks, review comments and head-branch fixes.
For `verify`, start directly with that reference. Report the PR link, draft state and checks actually
observed for the final head. A cancelled, skipped or timed-out target check is not a pass.
