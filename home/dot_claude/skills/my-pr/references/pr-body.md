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

Save the Japanese body as `$MY_PR_ARTIFACT_DIR/pr-body.md`. From the repository root, write
the exact task-owned paths to `$MY_PR_ARTIFACT_DIR/task-paths.txt`, one repo-relative path per
line, including new files. For a body-only update, list the PR's changed paths. Keep unrelated
changes out of the list and commit. Validate locally and pass
[push safety](branching.md#upstream-base-and-push). When a commit and push are needed, chain them
with `&&` and submit only after both succeed.

Use the confirmed PR head branch and run one command. The helper checks the body, the task paths
and the live branch on `origin` before calling GitHub.

```bash
source "/absolute/path/to/artifact.env" &&
bash "$HOME/.claude/skills/my-pr/scripts/submit-pr.sh" \
  "$MY_PR_ARTIFACT_DIR/pr-body.md" "$MY_PR_ARTIFACT_DIR/task-paths.txt" \
  create "$BASE_BRANCH" "TITLE"
```

For an existing PR, replace the last line with `edit "$PR_NUMBER"`. Append `--attach <file>` for
each referenced image or video, using the same path in the body. Verify the returned PR's branches
and attachments. If submission failed ambiguously, look up the PR before retrying.
