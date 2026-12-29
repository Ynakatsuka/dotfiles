---
name: my-decision-note
description: >-
  Writes the `note` content for a Homeport Inbox item that asks the user to confirm or decide
  (「判断ノート」). Use before every post_inbox_item that needs an answer, such as a PR check, a design
  choice, a result, a plan, or an incident. Not for progress reports or standalone HTML.
compatibility: >-
  Needs the ccv-user-question MCP server (Homeport) with post_inbox_item that has a `note` field,
  and preview_image. The Japanese pass uses Antigravity CLI (agy) and the my-japanese-editor
  skill.
---

# Decision Note

Give only the content. Homeport lays it out, so write no HTML or CSS and register no artifact.

## 1. Choose the template

Every item that waits for the user gets a note.

- **Leave `note` out** when the title, the summary, and a plain body of at most 400 characters
  and 8 lines say everything. Homeport makes a `short` note from them.
- **Write `note`** when the decision rests on images, checks, numbers, a comparison, or commands,
  or when the body would be longer or need headings or a table.

| Template | Use it for | Give, besides `conclusion` |
|---|---|---|
| `short` | One question with a few reasons | `points`, `steps` |
| `verify` | Checking a finished change, such as a pull request | `checks`, before and after `images` |
| `compare` | Choosing between options | `comparison`: an image or flow per option, rows of differences |
| `result` | Numbers from an experiment or a measurement | `metrics`, `bars`, `caveats` |
| `story` | A proposal or finding that needs an argument | `chapters`, each with one figure |
| `incident` | A failure and its fix | `incident`, `timeline` |
| `plan` | Work in stages that needs approval or an update | `plan`, `timeline` |

Homeport picks the template from the parts you give. Set `template` only when the parts fit
several and the pick would be wrong. Any template but `short` takes the other parts too, and all
take `remaining` and `links`. The tool definition has the fields and their limits.

## 2. Write the content

Read `$HOME/.local/share/homeport-writing/references/style.md` first; it holds the user's preferences. Also:

- Write plain text in the user's language: short sentences with a clear subject, terms explained
  at first use, identifiers in backticks, no other Markdown.
- Include only what the user needs to understand and decide. Leave out history, how you
  investigated, and what you tried.
- Show what speaks against the conclusion: worse numbers in `bars`, `significant: false` for a
  difference within noise, `ng` and `skip` checks, and limits in `caveats` or `remaining`. Name
  a failed or unconfirmed point in `conclusion` too when it bears on the decision.
- For numbers, options, or a proposal, follow `$HOME/.local/share/homeport-writing/references/fair-comparison.md`. `bars` draws only
  the difference, so put the ratio in the `label` (「学習時間（2.1倍）」), and list what was not
  measured in `caveats` as 「未測定: …」. When `bars` or `metrics` is full, drop an improvement
  before a worse number.
- In a `story`, the chapters' `conclusion` lines read from top to bottom must tell the whole
  argument. Let the figure (`image`, `flow`, or `bars`) carry each chapter and put details in
  its `table`.
- For an image, call `preview_image` and use the `previewId` it returns; say in `alt` what it
  shows. Use `flow` for a simple sequence; for longer architecture or mechanism explanations, use
  `my-explain` to register an HTML artifact and attach it (or link its `htmlUrl` in `note.links`)
  when calling `post_inbox_item`.
- Name each link after its destination, never 「こちら」 or 「詳細」.

A verification, as passed to `post_inbox_item`:

```json
{
  "kind": "proposal",
  "confirmation": "verification",
  "title": "一覧の絞り込みを確認して、マージしてよいですか",
  "summary": "絞り込みは期待どおりに動きます。0件のときの文言だけが未確認です。",
  "note": {
    "tags": ["検証", "予定アプリ #128"],
    "conclusion": "マージしてよい状態です。絞り込みは期待どおりに動き、0件のときの文言だけが未確認です。",
    "images": [
      { "previewId": "01K00000000000000000000011", "label": "before", "alt": "すべての予定が並ぶ一覧" },
      { "previewId": "01K00000000000000000000012", "label": "after", "alt": "今週の予定だけが出た一覧" }
    ],
    "checks": [
      { "name": "今週だけに絞る", "result": "ok", "detail": "24件が6件になる" },
      { "name": "幅 390px", "result": "warn", "detail": "条件が4つ以上だと2段になる" },
      { "name": "0件のときの文言", "result": "skip" }
    ],
    "links": [{ "label": "PR #128", "url": "https://example.com/pull/128" }]
  }
}
```

The `note` of a story:

```json
{
  "conclusion": "古い写真だけを安い保存先に移すと、費用を4割減らせます。",
  "chapters": [
    {
      "heading": "費用の中身",
      "conclusion": "費用の8割は、1年以上開かれていない写真です。",
      "table": { "columns": ["写真の時期", "1か月の費用"], "rows": [["1年以内", "10 ドル"], ["1年より前", "40 ドル"]] }
    },
    {
      "heading": "効果",
      "conclusion": "移すと費用は減りますが、古い写真は開くのが遅くなります。",
      "bars": [
        { "label": "1か月の費用", "before": 50, "after": 30, "unit": "ドル", "better": "lower" },
        { "label": "古い写真を開く時間", "before": 0.3, "after": 1.1, "unit": "秒", "better": "lower" }
      ]
    }
  ]
}
```

## 3. Polish the Japanese

Follow `$HOME/.local/share/homeport-writing/references/gemini-polish.md` for the sentences in `note`. Skip it for a `short` note.

## 4. Post

Call `post_inbox_item` with `note`, the usual title and summary, and, for a question, `options`
and `recommendedOption`. Keep the title and summary sufficient on their own, and do not repeat
the note in `body`. To change a note, post again with the same `fingerprint` and the whole `note`.

## 5. Keep the user's preferences

When the user comments on what a note says or how it reads, add one dated line to
`$HOME/.local/share/homeport-writing/references/style.md`, or rewrite the line it contradicts, before continuing. Edit the file that
`chezmoi source-path` prints for the deployed one and run `chezmoi apply` on the target; commit
only when asked. Tell the user which line changed. Comments on layout or color belong to
Homeport's templates: report them instead of working around them.
