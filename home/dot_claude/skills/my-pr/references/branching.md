# Branch and push safety

Treat `main`, `master`, `staging`, `production`, `develop`, and `release/*` as protected.
Commit or push directly only with explicit authorization and repository policy permitting it.
Check the current branch and both staged and unstaged diffs. Keep unrelated changes in place.
Split commits by purpose.

For an existing PR, confirm the number, base, head branch and head commit with
`gh pr view <number> --json number,baseRefName,headRefName,headRefOid`.
If the checkout has a different head or unrelated edits, review in a disposable clone of the
confirmed repository. Run `gh pr checkout "$PR_NUMBER"` there and verify `git rev-parse HEAD`
against `headRefOid`. Use the actual PR head branch for writes and verify its remote.

## Move task changes off a protected branch

Run the bundled move before committing on a topic branch:

```bash
bash "$HOME/.claude/skills/my-pr/scripts/move-changes-to-worktree.sh" "feat/example"
```

Pass `MY_PR_PATHSPEC_FILE` (newline-delimited) to isolate task paths among unrelated tracked
changes. For paths without whitespace, `MY_PR_PATHS` accepts a space-separated list.
`MY_PR_PATHSPEC_FILE` takes precedence. Pass only task-created untracked paths via
`MY_PR_UNTRACKED_FILE_LIST` (newline-delimited), or `TASK_CREATED_UNTRACKED_FILES` for simple
paths. The script refuses untracked symlinks. Preserve its exact `ORIG_REPO`, `WORKTREE_DIR`, and
`BRANCH` output. If it fails, leave the original untouched and diagnose the failure.

After confirming the copy matches both staged and unstaged changes, remove only verified
task-owned changes from the original checkout. In Bash, populate these arrays with exact paths
before running the corresponding lines. Omit any command whose array is empty.

```bash
git -C "$ORIG_REPO" reset HEAD -- "${STAGED_FILES[@]}"
git -C "$ORIG_REPO" checkout -- "${CHANGED_FILES[@]}" "${STAGED_FILES[@]}"
for f in "${TASK_CREATED_UNTRACKED_FILES[@]}"; do
  rm -f "$ORIG_REPO/$f"
done
git -C "$ORIG_REPO" status --short
```

Continue only when no task changes remain on the protected branch. Report unrelated changes left
there. Ask before restoring or deleting paths when ownership is unclear. Keep the new worktree
after PR creation.

## Upstream, base, and push

- On a topic branch, inspect `git rev-parse --abbrev-ref '@{upstream}'`. A clearly absent upstream is
  allowed. Resolve other errors. A protected upstream blocks writes until the destination is corrected.
- Fetch the base using `git fetch origin "+refs/heads/${BASE_BRANCH}:refs/remotes/origin/${BASE_BRANCH}"`.
  Updating a local base ref directly can advance a branch checked out elsewhere without updating its
  index and worktree.
- Before each push, run `bash "$HOME/.claude/skills/my-pr/scripts/check-push-destination.sh"`.
  Confirm the repository and destination. On a mismatch with a protected destination, get explicit
  authorization before pushing there. If no upstream is configured, use
  `git push -u origin HEAD:"$CURRENT_BRANCH"` after confirming the matching remote branch.
