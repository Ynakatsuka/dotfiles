---
name: my-decision-note
description: >-
  Writes the `note` content for a Homeport Inbox item that asks the user to confirm or decide
  (「判断ノート」). Use before every post_inbox_item that needs an answer, such as a business report,
  PR/screen check, design comparison, operational investigation, estimate, plan, or incident. Not
  for progress reports or standalone HTML.
compatibility: >-
  Needs the ccv-user-question MCP server (Homeport) with post_inbox_item that has a `note` field,
  and preview_image. The Japanese pass uses Antigravity CLI (agy) and the my-japanese-editor
  skill.
---

# Decision Note

Give only the structured content. Homeport lays it out, so write no HTML or CSS and register no
artifact. Works identically whether invoked directly or from an orchestrator-managed session.

## 1. Choose the template

Every item that waits for the user gets a note.

- **Leave `note` out** when the title, the summary, and a plain body of at most 400 characters
  and 8 lines say everything. Homeport builds a `short` note from them.
- **Default to `story` (`chapters`)** for everything except a short message (`short`), screen or
  PR verification (`verify`), or incident report (`incident`); use `plan`, `compare`, or `result`
  standalone only when chapters add nothing (see table).

| Template | Use it for | Main parts (besides `conclusion`) |
|---|---|---|
| `story` | Default for multi-point work: business reports, approval/ops investigations, design comparisons, explanations, proposals, estimates, experiments | `chapters` (1–7), each with a short `heading`, up to 2 figures (`table`, `comparison`, `bars`, `intervals`, `flow`, `graph`, `image`), and a 1-sentence `conclusion` |
| `short` | One quick question, notice, or reply draft | `points`, `steps`, `draft` (plus optional `remaining`, `links`, `checks`) |
| `verify` | Checking a finished screen or PR change | `checks`, before/after `images` |
| `incident` | A failure, cause chain, and fix | `incident`, `timeline` |
| `plan` | Staged work awaiting approval or an update | `plan`, `timeline` |
| `compare` | Standalone 2–4 option choice when chapters add nothing | `comparison` |
| `result` | Standalone headline metrics / before-after bars when chapters add nothing | `metrics`, `bars`, `caveats` |

**Omit `note.template` by default**; Homeport picks it from the parts given (`verify` for
`confirmation: "verification"` with `checks`/`images`, `incident` for `incident`, then `story`
whenever `chapters` is given). Never pass `"template": "result"`, `"compare"`, or `"short"`
alongside `chapters`. Homeport automatically extracts up to 3 headline metrics into a strip under
the opening conclusion from `metrics`/`bars` (omitted when none exist). With 2 or more chapters,
it builds a borderless opening index from each chapter's short `heading` (keep each `heading`
brief and scannable) and renders every chapter visual-first (`heading` → figures → `conclusion`
and `points`). Non-`verify` templates fold `checks` cleanly at the end. All templates accept
top-level `glossary`, `inquiry`, `remaining`, and `links`.

## 2. Write the content

Read `$HOME/.local/share/homeport-writing/references/style.md` first; it holds the user's
preferences. Also:

- Write plain text in the user's language: short sentences with a clear subject, identifiers in
  backticks, no other Markdown. Keep `draft.body` verbatim; in `inquiry`, quote or closely
  reconstruct a retrieved incoming message that the user has not seen (never invent missing text,
  and state if the original is unavailable).
- Include only what the user needs to understand and decide; leave out history and dead ends.
- Show what speaks against the conclusion: worse numbers in `bars`/`intervals`,
  `significant: false` for differences within noise, `ng`/`skip` checks, and limits in `caveats` or
  `remaining`. Name a failed, worse, or unconfirmed point in `conclusion` when it bears on the
  decision.
- Follow `$HOME/.local/share/homeport-writing/references/fair-comparison.md` for numbers, options,
  and proposals. `bars` displays the ratio (`×`) automatically whenever `unit` is not `"%"` and
  `before > 0`, `after > 0`, `before !== after` — do not duplicate the ratio in `bars[].label`.
  List unmeasured items in `caveats` as 「未測定: …」. When `bars` or `metrics` is full, drop an
  improvement before a worse number.
- **Glossary (`note.glossary`)**: optional, 1–8 entries of `{ term (<=60), meaning (<=180) }`
  (unique terms ignoring case/NFKC). Rendered as a single-row collapsible glossary bar (right under
  the opening index in a 2+-chapter `story`, or right under the conclusion otherwise) with subtle
  dotted-underline inline links (no superscript markers; tapping opens the glossary bar) matching
  `term` verbatim in prose.
  - Define **only** project-, product-, organization-, or model-specific terms, custom compounds,
    or internal acronyms actually used in the note, each in one plain sentence grounded in the
    session. Prefer plain words over internal symbols (`F3`, `r5`, `2A`).
  - **Never** define common terms from general business/work reporting, software/cloud/ops, or
    ML/statistics — Homeport whitelists them and never flags them.
  - On direct `post_inbox_item`, Homeport runs an undefined-term check on user-visible prose and
    rejects up to **2 times** (`check 1/2`, `check 2/2`) if undefined custom symbols, compounds, or
    unregistered acronyms remain. Replace internal codes with plain words, define in 1 sentence at
    first use, or add to `note.glossary`, then retry (after 2 rejections Homeport delivers
    unconditionally with an audit log).
- **Chapter figures (`chapters[]`)**: each chapter takes **at most 2 figures** among `table`,
  `comparison`, `bars`, `intervals`, `flow`, `graph`, and `image`, with **at most 1 `image`**.
  Choose by what the claim needs:

| What the chapter shows | Use | Key limits and rules |
|---|---|---|
| Rows/attributes, facts per item | `table` | 2–6 columns, 1–20 rows |
| 2–4 options with one recommended | `comparison` | 2–4 options (each optional `image` or `flow`, not both), 1–8 rows |
| Before/after numbers (cost, time, counts, KPIs, scores) | `bars` | 1–6 items; `before`/`after >= 0`; ratio (`×`) auto-shown when `unit !== "%"` and `before`/`after` are positive and differ |
| Ranges, estimate bounds, or baseline/target checks (budget, effort, SLA/latency, KPI spans, CIs) | `intervals` | Chapter-only (shared with reports); `unit`, `better`, optional `baseline` & `baselineLabel` (`baselineLabel` requires `baseline`), `rows` 1–12 (`label`, `value`, `margin >= 0`, optional `note`). Omit `baseline` for 0-centered diffs |
| Straight 2–6 step linear sequence | `flow` | At least one step must set `"mark": "ok" | "warn" | "ng"` (also in `comparison.options[].flow` and `incident.cause`); unmarked `flow` is rejected |
| Branching/merging/looping flows (approvals, handoffs, pipelines, cause trees) or named boundaries (orgs, permissions, systems) | `graph` | Chapter-only; `layout: "flow" | "layers"`, `zones` 1–4 (**required** for `layers`), `nodes` 2–10 (`id`, `label`, optional `sub`/`zone`/`tone`), `edges` 1–14 (`from`, `to`, optional `label`/`style`/`tone`). **No self-loops (`from === to`)**. IDs: ASCII `[A-Za-z0-9][A-Za-z0-9_-]{0,23}`. Keep `tone` mostly `neutral` (`accent` focus, `problem` issue) |
| Structures built-in parts cannot draw: actor lanes over time (sequence), 2-axis maps, >10 nodes / >4 zones / >14 edges / self-loops, or structural diffs | `image` via `my-diagram` | Call `preview_image` and pass `previewId` with a concise `alt` (max 1 `image` per chapter) |
| UI/screen layout mockups or before/after screen captures | `image` / `images` | Use `my-visual` for UI mockups; `preview_image` for screenshots |

- A long `plan`, `research`, `audit`, or `experiment` belongs in a Homeport report
  (`get_report_guide` + `register_artifact`), attached via `attachments`, keeping the note to what
  the user must decide. For detailed ADR/architecture rationale, use `my-explain` for the HTML
  artifact plus matching `story` chapters.
- Attach registered artifacts through `attachments`; `note.links` accepts only `http(s)` URLs. Name
  each link after its destination, never 「こちら」 or 「詳細」.

A `story` note example (omitting `template`; using `glossary`, `graph`, `intervals`, and `bars`):

```json
{
  "tags": ["提案", "購買ワークフロー"],
  "glossary": [
    { "term": "Tier2承認枠", "meaning": "月額50万円以上の外部委託に適用する部門長・法務の2段階承認経路です。" }
  ],
  "conclusion": "50万円未満の定型発注を自動承認へ切り替えると、平均リードタイムを半分にできます。監査サンプル抽出の運用手順だけが未確定です。",
  "chapters": [
    {
      "heading": "承認の境界と分岐",
      "conclusion": "金額で自動承認とTier2承認枠を分け、法務確認を50万円以上に絞ります。",
      "graph": {
        "layout": "layers",
        "zones": [
          { "id": "req", "label": "申請部署" },
          { "id": "appr", "label": "承認・法務", "tone": "accent" }
        ],
        "nodes": [
          { "id": "submit", "label": "発注申請", "zone": "req" },
          { "id": "auto", "label": "自動承認", "sub": "50万円未満・定型", "zone": "appr", "tone": "accent" },
          { "id": "tier2", "label": "Tier2承認枠", "sub": "部門長＋法務", "zone": "appr" },
          { "id": "issue", "label": "注文書発行", "zone": "req" }
        ],
        "edges": [
          { "from": "submit", "to": "auto", "label": "50万円未満・定型" },
          { "from": "submit", "to": "tier2", "label": "50万円以上または非定型" },
          { "from": "auto", "to": "issue" },
          { "from": "tier2", "to": "issue" }
        ]
      }
    },
    {
      "heading": "所要時間と工数の変化",
      "conclusion": "平均日数は半減しますが、月次監査の確認工数が2倍に増えます。",
      "intervals": {
        "unit": "営業日",
        "better": "lower",
        "baseline": 3,
        "baselineLabel": "目標上限 3日",
        "rows": [
          { "label": "現行（全件承認）", "value": 4.2, "margin": 1.1 },
          { "label": "提案（自動分岐）", "value": 2.0, "margin": 0.6, "note": "繁忙期含む見積り" }
        ]
      },
      "bars": [
        { "label": "月次監査の確認工数", "before": 2, "after": 4, "unit": "時間", "better": "lower" }
      ]
    }
  ],
  "remaining": ["月次監査の抽出割合（5%または10%）は法務確認待ち"]
}
```

## 3. Polish the Japanese

Follow `$HOME/.local/share/homeport-writing/references/gemini-polish.md` for the sentences in
`note`. Skip it for a `short` note. Keep `glossary[].term` verbatim so inline underlines keep
matching.

## 4. Post

Call `post_inbox_item` with `note`, the usual title and summary, and, for a question, `options`
and `recommendedOption`. Keep title and summary sufficient on their own, and do not repeat `note`
in `body`. To update a note, post again with the same `fingerprint` and the full `note`.

## 5. Keep the user's preferences

When the user comments on what a note says or how it reads, add one dated line to
`$HOME/.local/share/homeport-writing/references/style.md`, or rewrite the line it contradicts, before
continuing. Edit the file that `chezmoi source-path` prints for the deployed one and run
`chezmoi apply` on the target; commit only when asked. Tell the user which line changed. Comments on
layout or color belong to Homeport's templates: report them instead of working around them.
