---
name: my-diagram
description: >-
  Explain a mechanism, specification, flow, or structure with a diagram: answer the point in a
  few lines, draw the fitting diagram (architecture, flow, sequence, state transition, or
  annotated screen) as a phone-readable PNG, and walk through it by its numbers. Use when the
  user asks to explain or walk through how something works or is built, such as "〜を解説して",
  "〜を説明して", "仕組みを教えて", "仕様を教えて", "流れを教えて", "構成を教えて", "図解して",
  "図で", or "explain". Do NOT use for short factual questions that one or two lines answer
  (such as "このコマンドの意味は？"), proposing or comparing designs and UI (use my-mock),
  Inbox decision notes (use my-decision-note), or charts of real data (use dataviz).
compatibility: >-
  Needs agent-browser on PATH (playwright-cli as fallback) and a local Chromium. Long HTML
  explanations also use the my-decision-note and my-japanese-editor skills and Antigravity CLI
  (agy).
---

# Diagram Explanations

Draw the diagram without waiting for the user to ask for images. When the question turns out
to need only one or two lines, answer in prose and skip the rest of this skill.

## 1. Collect the facts

- Read the code, docs, or logs that define the behavior before drawing. Every box, arrow, and
  state must match something you confirmed: a file, function, route, table, or state name.
- Mark anything you inferred rather than confirmed, in the diagram and in the prose.

## 2. Choose the diagram

| The question is about | Draw |
|---|---|
| Parts and how they connect | 構成図: nodes inside groups for each process, machine, or service, arrows labeled with what flows |
| Steps in order and who does them | 流れ図: numbered steps top to bottom, an actor chip on each step |
| Statuses of one thing over time | 状態遷移図: states as pills, arrows labeled with the event that moves them |
| What a screen shows | 画面の説明図: the screen or a mock with numbered callouts |

- Draw one diagram per image and at most three images per answer. Split a larger topic into
  separate questions or move it to an HTML artifact (step 5).
- Number the parts the prose will mention (1, 2, 3). Use the identifiers and labels the user
  sees in the product or code, and write the rest in the user's language.
- Keep it vertical: flows go top to bottom, at most two nodes side by side. Put error, timeout,
  and cancel paths in a short note beside the step where they branch, not as extra lanes.

## 3. Render the PNG

- Copy `assets/diagram.html` as `diagram.html` in `/tmp/diagram-<topic>/`, outside the
  repository. Keep one `<section class="figure" id="fig-N">` per diagram and build it from the
  template's `.node`, `.arrow`, `.group`, `.chip`, `.num`, and `.note` classes. Use inline SVG
  only for shapes the classes cannot express. For a 画面の説明図, draw the screen as in the
  `my-mock` skill or embed a screenshot, then add the numbered callouts.
- Keep the template's sizes: figure width 640 px (600 to 700 px CSS), taller than wide, every
  text 18 px or larger, titles near 26 px. Use no network resources.
- Render each figure, as the `my-mock` skill does; `2` sets deviceScaleFactor 2:

  ```bash
  cd /tmp/diagram-<topic>
  agent-browser --session diagram set viewport 740 1000 2
  agent-browser --session diagram open "file:///tmp/diagram-<topic>/diagram.html"
  agent-browser --session diagram screenshot '#fig-1' fig-1.png
  agent-browser --session diagram close
  ```

- When agent-browser fails after one retry, report the error and use `playwright-cli`, following
  `playwright-cli --help`.
- Open each PNG and check it before showing it: no clipped or overlapping text, no missing
  glyphs, arrows pointing at the right nodes. Fix the HTML and render again until it is clean.

## 4. Answer

1. Start with two or three lines that answer the question directly.
2. Show the image. In CCV, when the `ccv-user-question` MCP server is available, call its
   `preview_image` once per PNG before the final response; it rejects paths outside the current
   project directory, so first copy the PNG into a directory there that `git check-ignore`
   confirms is ignored. Elsewhere, give the absolute PNG path.
3. Walk through the diagram in its numbering order, one short line or bullet per number
   (`1. …`). Add what the image cannot show: conditions, reasons, and the source file or
   command for each step. Do not repeat every label in the image.
4. End with the limits: inferred parts and anything not confirmed.

Write only what the user needs to understand the mechanism. Leave out the history of the code
and how you found the answer.

## 5. Long explanations

When the explanation needs more than three diagrams, several tables, or more than about 2000
characters, write it as an HTML artifact instead of a chat answer. It uses the same base as the
Homeport Inbox decision notes, kept in the `my-decision-note` skill; do not copy those files.

1. Read `$HOME/.claude/skills/my-decision-note/references/style.md` and the 「文章」 section of
   `$HOME/.claude/skills/my-decision-note/references/design-principles.md`. Their rules on
   width, images, `h2` headings, and choices apply; the note length limit of one or two phone
   scrolls does not.
2. Copy `$HOME/.claude/skills/my-decision-note/assets/note.html` to
   `.ccv/artifacts/explain-<topic>.html` under the current project; when
   `git check-ignore -q` fails for it, add `.ccv/` to the file that
   `git rev-parse --git-path info/exclude` prints.
3. Fill it for an explanation, keeping the template's styles:
   - Tags: `解説` as the kind and the system or component as the target.
   - Heading and emphasized box: the question as a topic line, then the two- or three-line
     answer from step 4.
   - One prose section per part of the explanation, each with an `h2` that names its content
     and short paragraphs. Put each diagram PNG from step 3 in the section's `.figure` as a
     `data:` URI with an `alt`, and walk through its numbers in the `ol.steps` list.
   - Delete the before-and-after images and the checks table unless you verified behavior to
     report. Use 「残っていること」 for inferred or unconfirmed parts, and links only for
     `https://` destinations; name source files with `<code>` in the prose instead.
   - Write for a 390 px phone and only what understanding needs: no history, no account of how
     you investigated, no list of things you tried.
4. Polish the Japanese with Gemini as
   `$HOME/.claude/skills/my-decision-note/references/gemini-polish.md` describes, check facts,
   numbers, and identifiers against your text, and report when agy could not be used.
5. Render it at 900 px and 390 px wide and confirm `document.documentElement.scrollWidth`
   equals the viewport width at both. Do not write questions or choices in the HTML; ask them
   with the agent's question tool.
6. Call `register_artifact` from the `ccv-user-question` MCP server, then reply with a
   three-line summary and the returned link.
