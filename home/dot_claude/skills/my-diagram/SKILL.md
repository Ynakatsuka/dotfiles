---
name: my-diagram
description: >-
  Generates phone-readable 2x PNG diagrams (system architecture, process flow, causal chain, and
  before/after or option structural comparisons) for reports, investigations, root-cause analyses,
  design comparisons, explanations, and proposals (「図解」「構成図」「フロー図」「因果図」「比較図」).
  Works for both user requests and orchestrator-delegated report tasks. Not for UI screen mockups
  (my-visual), standalone long-form ADR rationale HTML (my-explain), writing Homeport Inbox notes
  (the `note` of `post_inbox_item`), or simple metric bar charts when Homeport `note.bars` suffices.
compatibility: >-
  Needs python3 (standard library only) and agent-browser on PATH (playwright-cli as fallback)
  with local Chromium for 2x PNG capture. Works offline.
---

# Phone-Readable Report Diagrams

Create crisp, vertical-first diagrams readable on a phone without zooming, for any report that
needs visual structure: investigations, root-cause analyses, design comparisons, proposals, or
architecture explanations.

## 1. Pick the diagram kind

Choose the kind that matches the claim the diagram must carry:

| `kind` | Use it for | Core fields |
|---|---|---|
| `architecture` | System structure, boundaries, and component relations | `groups` (`label`, `layout`, `nodes`, `edge`), `relations` |
| `flow` | Ordered process, sequence, or state transitions | `steps` or `groups` (`actor`, `title`, `detail`, `note`, `edge`, `dashed`, `state`, `branches` max 2) |
| `cause` | Root cause, trigger, propagation, symptom, and fix | `factors`, `factorsEdge`, `chain` (`stage`, `title`, `detail`, `impact`, `edge`), `countermeasure` |
| `compare` | Structural before/after or option comparison (vertical cards) | `items` (2–4 cards with `label`, `badge`, `steps`, `points`), `verdict` |

- **Parallel branches from one origin**: Do not stack independent routes as sequential `flow`
  steps — vertical arrows make Route A look like it transitions into Route B. Use `architecture`
  (an origin group connected via `edge` to a parallel group with `layout: "grid"` or separate
  non-chained cards), use a single `flow` step's `branches` (max 2) only for a compact 2-way
  conditional split, or split multi-step routes into separate diagrams.
- **One point per diagram**: Split into separate PNG files instead of cramming unrelated topics or
  more than two columns side by side.

## 2. Generate the 2× PNG

Do not hand-write HTML or CSS when one of the four kinds fits. Pipe compact JSON to the bundled
renderer (`scripts/render_diagram.py`) so width (600–700 CSS px, default 640), font size
(>= 18 CSS px everywhere), contrast, and 2× capture scale are enforced deterministically.

1. In a Git repository, ensure `.ccv/artifacts/` is not tracked and is ignored without modifying
   tracked files: if `git check-ignore -q .ccv/artifacts/diagram-<slug>.png` fails, append `.ccv/`
   to the file printed by `git rev-parse --git-path info/exclude` and re-check.
2. Render directly to a 2× PNG (use `-B` so Python leaves no bytecode cache):

   ```bash
   mkdir -p .ccv/artifacts
   python3 -B "$HOME/.claude/skills/my-diagram/scripts/render_diagram.py" \
     --png - .ccv/artifacts/diagram-<slug>.png <<'EOF'
   { ... }
   EOF
   ```

   Useful flags:
   - `--schema [architecture|flow|cause|compare]` prints valid example JSON for all or one kind.
   - `--check <input>` validates the JSON without launching a browser or writing files.
   - Without `--png`, the script writes the self-contained HTML file instead of capturing a PNG.

   The `--png` mode opens the rendered HTML in a fresh `agent-browser` session at viewport
   `(width + 100) × 1200` with 2× scale, verifies in-browser that all visible text is `>= 18px`
   and `#diagram` has no horizontal overflow, captures `#diagram`, validates the resulting PNG
   header and 2× width, and closes the session even on failure. Readability failures stop
   immediately without fallback; if `agent-browser` fails twice at runtime, it falls back to
   `playwright-cli` with the same 2× context, `#diagram` capture, and readability checks, and
   reports it in the JSON output (`fallback_from`).

3. For a custom diagram that none of the four kinds can express, build a local HTML/SVG file with
   the same constraints (width 600–700 CSS px, vertical-first layout, all visible text/labels
   `>= 18 CSS px`, `agent-browser` 2× capture, session closed on exit) and verify computed font
   sizes before capture.

## 3. Inspect before registering

Always open the generated PNG with your image-reading tool and check it at phone width before
sharing:

- Every label, chip, badge, and arrow annotation is readable without zooming (`>= 18 CSS px`).
- No overlapping text, clipped boxes, broken wrapping, or overflowing edges.
- Arrows and labels match the text of the surrounding report or `story` chapter.

If anything looks cramped or unclear, tighten the wording, split into two diagrams, and re-run.

## 4. Deliver

- **In Homeport (when `preview_image` is available)**: save the PNG under `.ccv/artifacts/`, call
  `preview_image` once per PNG with a concise Japanese caption describing what the figure shows,
  and pass the returned `previewId` (or use it in a `story` chapter's `image` field).
- **Outside Homeport**: return the absolute PNG path (and source HTML path if saved).

## 5. Minimal JSON examples

Common fields for all kinds: `kind`, `title` (required), `subtitle`, `width` (`600..700`, default
`640`), `caption` (optional). Backticks (`` `id` ``) render as `<code>`. `tone` is `1` (blue),
`2` (green), `3` (amber), `4` (purple), or `5` (red).

```json
{
  "kind": "cause",
  "title": "夜間バッチ遅延の因果関係",
  "subtitle": "索引欠落による全件走査がロック待ちを連鎖させた",
  "factors": [
    { "label": "データ量 3.2 倍増", "tone": 3 },
    { "label": "複合索引の欠落", "tone": 5 }
  ],
  "chain": [
    {
      "stage": "直接原因",
      "tone": 5,
      "title": "集計クエリが全件走査へフォールバック",
      "detail": "実行時間が 0.4 秒 → 18 秒へ悪化",
      "edge": "長時間ロックを保持"
    },
    {
      "stage": "波及",
      "tone": 3,
      "title": "後続ジョブがロック待ちで滞留",
      "impact": "接続プール枯渇",
      "edge": "タイムアウト連鎖"
    },
    {
      "stage": "現象",
      "tone": 5,
      "title": "朝のレポート配信が 45 分遅延"
    }
  ],
  "countermeasure": {
    "target": "直接原因で遮断",
    "title": "複合索引 `(tenant_id, created_at)` を追加",
    "detail": "実行時間を 0.3 秒へ短縮"
  }
}
```

Run `python3 -B "$HOME/.claude/skills/my-diagram/scripts/render_diagram.py" --schema` to inspect
full examples for `architecture`, `flow`, `cause`, and `compare`.
