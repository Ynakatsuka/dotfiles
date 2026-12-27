# Draft PR body and submission

Write a concise Japanese title under 70 characters. Include ticket IDs only if already in the
branch or task. Use relevant sections from `概要`, `変更内容`, `変更理由`, `影響範囲`, `テスト内容`,
`レビュー観点`, and `関連情報`. Include real commands and results, or the reason a check could
not run. Preserve useful context when updating a body. Give the shortest way to confirm the result
under `確認方法` when the test section does not already provide it.

For rendered changes, capture the same page, state, data and viewport before and after. Use a
headless browser in the merge-base worktree and at PR head. Save under `MY_PR_ARTIFACT_DIR` and
crop to the changed area when necessary (`uv run --with pillow python <script>` if cropping).
Add a full-page or mobile pair when layout or responsiveness changed. If the app cannot run,
record why under `テスト内容`.

```markdown
| 変更前 | 変更後 |
| --- | --- |
| ![変更前](./before.png) | ![変更後](./after.png) |
```

For measured claims or comparisons, follow
`$HOME/.local/share/homeport-writing/references/fair-comparison.md` and include adverse changes
in the same table. Highlight review risks such as contracts, security, migration or recommendations
left for later when relevant.

Save the actual Japanese body as `$MY_PR_ARTIFACT_DIR/pr-body.md`. Source the current run's
absolute state file in every independent shell call. Validate locally and pass
[push safety](branching.md#upstream-base-and-push) before pushing. If authorized, run the applicable
command, using the confirmed base and head. Verify the returned PR is on the expected branches.

```bash
source "/absolute/path/to/artifact.env"
PR_BODY_FILE="$MY_PR_ARTIFACT_DIR/pr-body.md"
gh pr create --draft --base "$BASE_BRANCH" --head "$CURRENT_BRANCH" \
  --title "TITLE" --body-file "$PR_BODY_FILE" --assignee @me
```

For an existing PR, run `gh pr edit "$PR_NUMBER" --body-file "$PR_BODY_FILE"`.
Append `--attach <file>` for each referenced image or video, with the same path in the body
(`![修正後](./after.png)` for an attached `./after.png`). Verify attachment results before
reporting completion. If submission failed ambiguously, look up the PR before retrying.
