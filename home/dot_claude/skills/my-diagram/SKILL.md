---
name: my-diagram
description: >-
  Draws phone-readable structure diagrams as 2x PNG for reports, investigations, design
  comparisons, explanations, and proposals (「図解」「構成図」「フロー図」「因果図」「比較図」
  「状態遷移図」「シーケンス図」): what crosses a boundary, merges and loops, exchanges over time,
  two-axis maps, and changes in a structure. Draws free-form SVG/HTML and checks text size and
  overflow before capture. Use on a user request or, without one, when a report or delegated task
  has a structure that text or a table cannot show at a glance. Not for tables, numbers, stages,
  checks, or straight step lists that Homeport reports and notes draw themselves, UI mockups
  (my-visual), long design rationale (my-explain), or Inbox note text (the `note` of
  `post_inbox_item`).
compatibility: >-
  Needs python3 (standard library only) and agent-browser on PATH (playwright-cli as fallback)
  with local Chromium for 2x PNG capture. Works offline.
---

# Structure Diagrams

Draw only what the reader has to see to understand. Decide on the claim first, then draw the one
picture that proves it.

## 1. Decide whether to draw

Draw when the claim is about **how things connect**, and a sentence or a table would make the
reader rebuild that in their head:

| The claim is about | Draw |
|---|---|
| What sits inside or outside, and what crosses the line | Boundary diagram |
| Work that comes back, or paths that meet again | States with loops and merges |
| Who does what while someone else waits | Lanes over time |
| Where candidates fall on two independent axes | Two-by-two map |
| Which parts of a structure are removed and added | One structure with the difference marked |

Do not draw what Homeport draws itself. Give it the data instead:

| Content | Homeport part |
|---|---|
| Rows and columns, facts per item | `table` |
| Before and after numbers | `bars` |
| Values with a range of noise | `intervals` (report) |
| Options and how they differ | `comparison` |
| Stages of a plan, what happens if, when to stop | `stages`, `branches`, `stops` (report) or `plan` (note) |
| Cost | `cost` (report) |
| How sure each cause is | `evidence` (report) |
| Pass or fail against a line | `criteria` (report) or `checks` (note) |
| Audit findings | `findings` (report) |
| 2 to 6 steps in one straight line | `flow` |

"Report" is the JSON of `get_report_guide` and `register_artifact`; "note" is the `note` of
`post_inbox_item`. Where neither is available, use a Markdown table or list.

**Never put a list into boxes.** If the picture is a stack of cards joined by downward arrows, or
if it still makes sense with every line removed, it is a list: use the part above or plain text.

## 2. Draw it

1. Write the claim as the title, in one short sentence. One claim per picture.
2. Read [references/patterns.md](references/patterns.md) and copy the closest pattern. It has the
   shared classes, the drawing rules, and a working fragment for each row of the first table. Mix
   patterns or draw something else when the facts need it.
3. In a Git repository, keep the output out of commits: if
   `git check-ignore -q .ccv/artifacts/diagram-<slug>.png` fails, append `.ccv/` to the file that
   `git rev-parse --git-path info/exclude` prints.
4. Save the drawing next to the PNG, so a fix does not start over, and capture it:

   ```bash
   mkdir -p .ccv/artifacts
   python3 -B "$HOME/.claude/skills/my-diagram/scripts/render_diagram.py" \
     --html .ccv/artifacts/diagram-<slug>.html .ccv/artifacts/diagram-<slug>.png
   ```

Input is a file or `-` for stdin:

| Input | What the script adds |
|---|---|
| HTML fragment (usual) | White padded frame, palette, fonts, `h1` and `p` styles, classes, arrowhead |
| One `<svg>`, or an `.svg` file | The same, but the SVG fills the frame edge to edge |
| Full HTML document | No style. Give the element to capture `id="diagram"` and its width |

`--width 600..700` sets the frame (default 640). A drawing is static: scripts do not run, nothing
is fetched, and images must be embedded as `data:` URIs.

The script saves a PNG only when all of these hold in the browser; otherwise it exits 1 and names
what is at fault: every visible text is at least 18px **as rendered** (`<text>` and
`<tspan>` after `viewBox` and `transform` scaling included), the frame has the requested width,
nothing overflows it sideways, no text or shape runs out of it, and every image loads. Fix the drawing; never work around the
check.

## 3. Look at it

The script cannot see overlap, a `clip-path` or mask that hides a label, or meaning. Open the PNG with your image-reading tool and check:

- No text touches a line, a box edge, or other text.
- Every arrow starts and ends where it should, and its direction matches the facts.
- The claim is clear within a few seconds, and names match the surrounding text.

Fix and capture again until all three hold.

## 4. Deliver

- **In Homeport**: call `preview_image` once per PNG with a caption in the user's language. Pass
  the returned `previewId` to a report chapter's `images` (at most 2) or a note chapter's `image`.
- **Elsewhere**: return the absolute path of the PNG.

## 5. JSON shortcut

For a simple stacked picture, JSON needs no coordinates. Use it only when the picture passes the
list test in section 1. It cannot draw loops, merges, lanes, or lines that cross a boundary.

| `kind` | Fits |
|---|---|
| `architecture` | Grouped components, few relations |
| `flow` | Steps by different actors, with a branch of at most 2 |
| `cause` | Several factors joining into one chain, with the fix |
| `compare` | 2 to 4 structures as cards |

`--schema <kind>` prints a complete example, `--check <input>` validates without a browser, and
`--png <input> <output.png>` captures with the same checks.
