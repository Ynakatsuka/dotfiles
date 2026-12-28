---
name: my-visual
description: >-
  Draws phone-readable diagrams (「解説して」「説明して」「仕組みを教えて」「図で」) and UI mock proposals
  (「デザイン案」「モック」「画面設計」「レイアウト案」), and applies 10 UI quality principles when building or
  refining screens (「画面を直して」「UIを直して」「見た目を整えて」「UI改善」). Use for mechanism explanations,
  UI proposals, and UI implementation or polish. Not for finding where code lives, short factual
  answers, non-UI or API bug fixes, screenshots of a finished change on their own, writing Homeport
  Inbox notes, or charts of data.
compatibility: >-
  Rendering diagrams, mockups, or visual checks needs agent-browser on PATH (playwright-cli as
  fallback) and a local Chromium; rendering works offline. Long HTML explanations also use
  my-japanese-editor and Antigravity CLI (agy).
---

# Diagrams, UI Mocks, and UI Polish

Use only the workflow that matches the request, for both assigned work and requests naming this
skill. For screen implementation or polish, follow **Build or refine a screen** and skip the
diagram and mock-sheet steps below. Answer short factual questions in prose when a diagram would
add no information.

## Build or refine a screen

1. Read [the 10 UI principles](references/ui-principles.md) before editing the UI.
2. Check the target screen or component against all 10 items and fix violations directly in the
   source files. Do not create `compare.html` mock sheets or diagram images unless the request also
   asks for proposals or diagrams.
3. When the app or page can run, inspect the rendered screen in a browser to verify all 10 items.
   Capture before-and-after screenshots at the same viewport width when the request or workspace
   rules call for visual verification.

## Explain how something works

1. Trace the behavior in the code, docs, or logs. Tie each box, arrow, and state to a verified
   source. Label inferences. Use the product or code names and the reader's language.
2. Copy [diagram.html](assets/diagram.html). Group connected parts by process, machine, or service
   and label what crosses each connection. Show steps top to bottom, name the actor for each step,
   and put error, timeout, and cancellation paths beside the branch. For state diagrams, label the
   events that change state. For a screen explanation, use callouts on a mock or screenshot.
3. Use one `.figure` section per diagram, at most two nodes side by side, and numbered callouts for
   the parts the prose will explain. Render one PNG per diagram. For a short explanation, show up to
   three PNG images, lead with the answer, and explain the callouts in order. Add any conditions and
   source locations that matter. Mark remaining unknowns.
4. For more than three diagrams, several tables, or roughly 2,000 characters, use
   [the HTML explanation workflow](references/html-explanation.md).

## Show screen proposals

1. Read [the 10 UI principles](references/ui-principles.md) and apply all 10 items to every
   proposal. Use the requested viewport and differences between proposals. If no count is given,
   make two or three meaningfully different proposals. Copy [compare.html](assets/compare.html) as
   `mock.html` and keep one section per proposal. Use realistic labels, controls, and sample data
   in the reader's language.
2. Use a 640 × 960 CSS px frame by default, including when the image will be read on a phone.
   Use an actual mobile viewport only if the brief asks to show the product at that viewport.
   For a desktop product show the changed region, or give the full screen with a zoomed crop.
   Render each proposal to its own PNG. Combine proposals in one image only if explicitly requested.
3. Deliver the inspected images in recommended order with a benefit and drawback for each.
   When the task calls for a decision, show the images before using the question tool or Inbox
   options. In an assigned work session without those tools, return the files and the decision
   needed to the caller so it can show the images and ask. If the brief already specifies the
   choice, finish the work it authorizes without asking again.
4. Implement a chosen proposal only when implementation is in the request, following **Build or
   refine a screen** above. Capture the real before and after states with dummy data in separate
   images at the same viewport width (600 to 700 CSS px at 2× scale for each changed region, or
   full screens paired with zoomed crops).

## Render, inspect, and deliver

Use this section for diagrams, mock proposals, and before-and-after captures.

- Work in a temporary folder unless a path is requested. Use local HTML and CSS, embedded
  assets, and inline SVG where a shape needs it. Use a vertical frame 600 to 700 CSS px wide by
  default, body text at least 18 CSS px, and headings near 26 CSS px.
- Choose a fresh browser session and use a viewport at least 100 px wider than the frame.
  The third viewport argument sets the pixel scale to 2×.

  ```bash
  browser_session="visuals-$$"
  agent-browser --session "$browser_session" set viewport 740 1000 2
  agent-browser --session "$browser_session" open "file://$PWD/diagram.html"
  agent-browser --session "$browser_session" screenshot '#fig-1' fig-1.png
  agent-browser --session "$browser_session" close
  ```

  For mockups use `mock.html` and an element selector such as `#option-a`. Close the browser after
  capture, including on failure. If agent-browser remains unavailable after one retry, use
  `playwright-cli` with its local help and report the fallback.
- Inspect the computed font size of visible text in the browser before capturing. Keep body text,
  labels, dates, and captions at 18 CSS px or larger. The 2× capture scale only changes image
  resolution. Open each PNG at phone preview width and check glyphs, clipping, overlap, frame
  overflow, and arrow endpoints. Fix and capture again until the result is readable.
- In CCV, copy PNG files to `.ccv/artifacts/` and call `preview_image` once per PNG. Keep them out of
  version control. If `git check-ignore -q` shows they are unignored, add `.ccv/` to the local
  exclude file from `git rev-parse --git-path info/exclude`. Without a preview tool, return the
  absolute PNG and source HTML paths to the user or caller.
