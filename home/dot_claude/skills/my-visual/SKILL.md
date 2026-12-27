---
name: my-visual
description: >-
  Draws images readable on a phone: diagrams that explain a mechanism, flow, specification, or
  structure (「解説して」「説明して」「仕組みを教えて」「図で」), and mock screens that compare design proposals
  (「デザイン案」「モック」「画面設計」「レイアウト案」). Use for explanations of how something works and UI
  proposals. Not for finding where code lives, short factual answers, implementing a chosen design,
  screenshots of a finished change on their own, writing Homeport Inbox notes, or charts of data.
compatibility: >-
  Needs agent-browser on PATH (playwright-cli as fallback) and a local Chromium. Rendering works
  offline. Long HTML explanations also use my-japanese-editor and Antigravity CLI (agy).
---

# Diagrams and UI Mock Images

Use the workflow for the requested output, then follow the shared rendering and delivery steps.
A question that needs only one or two lines can be answered in prose.

## Explain a mechanism with a diagram

1. Read the code, docs, or logs that define the behavior. Match every box, arrow, and state to
   a verified file, function, route, table, or state. Mark inferences in the diagram and prose.
2. Choose the diagram that answers the question:

   | Question | Diagram |
   |---|---|
   | Parts and connections | 構成図: group nodes by process, machine, or service and label arrows with what flows |
   | Steps and actors | 流れ図: stack numbered steps and add an actor chip to each |
   | Status changes | 状態遷移図: draw states as pills and label arrows with the events that move them |
   | What a screen shows | 画面の説明図: draw it using the mock workflow or embed a screenshot, then add numbered callouts |

3. Draw flows top to bottom with at most two nodes side by side. Put error, timeout, and cancel
   paths in a short note beside their branch. Number the parts the prose will mention. Keep
   identifiers and labels from the product or code and write the rest in the user's language.
4. Copy `assets/diagram.html` to the temporary folder. Keep one
   `<section class="figure" id="fig-N">` per diagram. Use the template's `.node`, `.arrow`,
   `.group`, `.chip`, `.num`, and `.note` classes. Use inline SVG for shapes the classes cannot
   express. Render one diagram per image and use at most three images in a chat answer.
5. Answer in two or three lines, show the images, and walk through the numbers in order, one
   short line or bullet per number. Add conditions, reasons, and source files or commands the
   diagram cannot show. End with inferences and unconfirmed points. Leave out the history of
   the code and the investigation.

### Long HTML explanations

Use an HTML artifact when the explanation needs more than three diagrams, several tables, or
more than about 2,000 characters.

1. Read `$HOME/.local/share/homeport-writing/references/style.md` and the 「構成と部品」 and
   「文章」 sections of `$HOME/.local/share/homeport-writing/references/design-principles.md`.
   Apply their width, image, heading, and choice rules. The length limit for Inbox notes does
   not apply.
2. Copy `$HOME/.local/share/homeport-writing/assets/note.html` to
   `.ccv/artifacts/explain-<topic>.html` and keep the template's styles. Set the kind to
   「解説」, name the system or component, and put the user's question and the two- or
   three-line answer in the heading and emphasized box.
3. Use one `h2` section per part of the explanation. Embed each diagram in its section's
   `.figure` as a `data:` URI with an `alt`. Walk through the numbers in `ol.steps`.
   Remove the before-and-after images and checks table unless you verified behavior to report.
   Use 「残っていること」 for inferences or unconfirmed points. Use `https://` links and
   mark source files as `<code>` in prose.
4. Polish the Japanese per `$HOME/.local/share/homeport-writing/references/gemini-polish.md`.
   Check facts, numbers, and identifiers, and report when agy could not be used.
5. Render at 900 px and 390 px. At both sizes, verify that
   `document.documentElement.scrollWidth` equals the viewport width. Send questions through
   the question tool.
6. Keep the artifact out of Git as described below. Call `register_artifact` in CCV and reply
   with a three-line summary and the returned link.

## Propose screen designs with mock images

1. Settle the screen, target viewport, and what the options need to differ in. Propose two or
   three structurally different options, or one when the user asked for one.
2. Copy `assets/compare.html` as `mock.html` in the temporary folder. Keep a
   `<section class="option">` per proposal, title them `A: <name>` and so on, and set
   `--frame-w` and `--frame-h`. Add realistic labels, controls, and sample data in the user's
   language. Size the content relative to the frame so all options use the same viewport.
3. Use a `640x960` frame by default. For a mobile screen use `390x844` or the real mobile
   viewport. For a desktop screen, frame the part that differs or provide a whole screen and a
   zoomed crop of the changed part.
4. Render each option to its own PNG. Combine them side by side only when the user requests it,
   since a phone-width preview makes a combined image hard to read.
5. Show the options in recommended order with a one-line benefit and drawback each. Ask for the
   choice with the question tool or Inbox options, outside the mock HTML.
6. After the user chooses, implement the chosen option in the project's stack. Capture the real
   screen before and after with one image per state, 600 to 700 px CSS wide at deviceScaleFactor 2.
   Crop to the changed part or pair the full screen with a zoomed crop.

## Render and deliver images

- Work in a temporary folder outside the repo unless the user names a location. Use inline HTML
  and CSS, without CDN fonts, scripts, or images. Use text or inline SVG for icons.
- Make each image readable in a roughly 360 px Inbox preview. Use a vertical frame 600 to 700 px
  wide by default, body text at least 18 px, and headings near 26 px.
- Render the local file directly with headless Chromium. Size the viewport at least 100 px
  wider than the frame. The third `set viewport` argument sets deviceScaleFactor 2.
  An element screenshot can capture content extending below the viewport.

  ```bash
  agent-browser --session visuals set viewport 740 1000 2
  agent-browser --session visuals open "file://$PWD/diagram.html"
  agent-browser --session visuals screenshot '#fig-1' fig-1.png
  agent-browser --session visuals close
  ```

  Use `mock.html` and selectors such as `#option-a` for mocks. If agent-browser still fails
  after one retry, report the error and use `playwright-cli` following its help.
- Open every PNG before showing it. Check text for clipping, overlap, and missing glyphs, frames
  for overflow, and arrows for correct endpoints. Fix the HTML and render again as needed.
- In CCV, copy each PNG to `.ccv/artifacts/` inside the project and call `preview_image` once
  per PNG. If `git check-ignore -q` reports an artifact is tracked by default, add `.ccv/` to
  the file returned by `git rev-parse --git-path info/exclude`. Elsewhere, give the absolute PNG
  and HTML paths.
