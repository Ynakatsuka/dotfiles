# PR Body

Use this reference when creating or updating a PR.

## Title

- Keep it under 70 characters.
- Use a concise user-facing summary.
- Do not include ticket IDs unless the branch or task context already uses one.

## Body template

Write the PR body in Japanese.

```markdown
## 概要

## 確認方法

## 変更内容
-

## 変更理由

## 影響範囲

## テスト内容
- [ ]

## レビュー観点

## 関連情報
```

Omit sections that do not apply.

## Confirmation

Use `## 確認方法` for the shortest way a reviewer can check the result, chosen as the global evidence rule describes: a URL or path to open, a command to run, or before-and-after screenshots. Omit the section when `## テスト内容` already is that way.

When the diff changes rendered UI, such as components, styles, templates, or copy, `## 確認方法` must show before-and-after screenshots:

- Capture the before image from the merge base in a temporary `git worktree` and the after image from the PR head, using the same page, state, data, and viewport. Use a headless browser and save the images under `$MY_PR_ARTIFACT_DIR`.
- Crop to the changed area when the full page hides the difference; add a full-page or mobile pair only when layout or responsiveness changed. Pillow is not installed and ImageMagick is not available: crop or combine images with `uv run --with pillow python <script>`, never a bare `python -c "from PIL import Image"`.
- Lay them out side by side:

```markdown
| 変更前 | 変更後 |
| --- | --- |
| ![変更前](./before.png) | ![変更後](./after.png) |
```

If the app cannot run locally, state the reason under `## テスト内容` instead of omitting the screenshots silently.

Reference an image or video in the body by the path passed to `--attach`, such as `![修正後](./after.png)`; `gh` rewrites the reference to the uploaded asset.

## Test content

List commands actually run and their results. If verification was not possible, state the exact reason.

Examples:

```markdown
## テスト内容
- [x] `pnpm test` — pass
- [x] `pnpm lint` — pass
```

```markdown
## テスト内容
- [ ] 未検証: このリポジトリに変更範囲向けの検証コマンドが明記されていませんでした
```

## Measured results

When the body claims a measured effect (speed, accuracy, cost, size) or compares approaches, follow `$HOME/.claude/skills/my-decision-note/references/fair-comparison.md`, and put what got worse in the same table as what improved.

## Review focus

Mention risks that reviewers should prioritize:

- behavior changes
- compatibility
- security-sensitive paths
- migration or config impact
- intentionally skipped recommendations

## Japanese PR body

Write and proofread the Japanese PR body directly from the diff, task context, any existing PR body, and verification results. Check that the body preserves information reviewers need and that its claims match the evidence. Preserve Markdown headings, checkboxes, commands, paths, numbers, and the distinction between completed and unverified checks.

## Create/update commands

Use a repo-local body file under the my-pr artifact directory. Do not use `/tmp/pr-body.md`.
Replace `/absolute/path/to/artifact.env` with the exact state-file path printed by `prepare-review-artifacts.sh`. Source it in every independent shell call; do not rely on a previous export.

```bash
source "/absolute/path/to/artifact.env"
PR_BODY_FILE="$MY_PR_ARTIFACT_DIR/pr-body.md"
cat >| "$PR_BODY_FILE" <<'EOF'
## 概要

## 変更内容
-

## テスト内容
- [ ]
EOF
```

Create a draft PR when none exists.

```bash
source "/absolute/path/to/artifact.env"
PR_BODY_FILE="$MY_PR_ARTIFACT_DIR/pr-body.md"
gh pr create --draft --title "TITLE" --body-file "$PR_BODY_FILE" --assignee @me
```

Update an existing PR body.

```bash
source "/absolute/path/to/artifact.env"
PR_BODY_FILE="$MY_PR_ARTIFACT_DIR/pr-body.md"
gh pr edit --body-file "$PR_BODY_FILE"
```

Append `--attach <file>` to either command for each image or video the body references.

Never stage or commit `.tmp/my-pr/`.
