---
name: my-visual
description: >-
  Draws mock screen images readable on a phone to compare UI and layout proposals
  (「デザイン案」「モック」「画面設計」「レイアウト案」). Use when proposing or comparing screen designs before
  implementation. Not for general report diagrams such as system architecture, process flows,
  causal chains, or structural comparisons (my-diagram), explaining ADRs, architectures, or how
  something works (my-explain), finding where code lives, short factual answers, implementing a
  chosen design, screenshots of a finished change on their own, writing Homeport Inbox notes, or
  charts of data.
compatibility: >-
  Needs agent-browser on PATH (playwright-cli as fallback) and a local Chromium. Rendering works
  offline.
---

# UI Mock Images

Use this workflow only for UI and screen layout mockups (both assigned work and requests naming
this skill). For non-UI diagrams (system architecture, process flows, causal diagrams, or
before/after structural comparisons), use `my-diagram` instead. Finish the images, inspect them,
and deliver them before asking for a design choice.

## Show screen proposals

1. Apply the 10 UI principles in `my-design` to every proposal. Use the requested viewport and
   differences between proposals. If no count is given, make two or three meaningfully different
   proposals. Copy [compare.html](assets/compare.html) as `mock.html` and keep one section per
   proposal. Use realistic labels, controls, and sample data in the reader's language.
2. Use a 640 × 960 CSS px frame by default, including when the image will be read on a phone.
   Use an actual mobile viewport only if the brief asks to show the product at that viewport.
   For a desktop product show the changed region, or give the full screen with a zoomed crop.
   Render each proposal to its own PNG. Combine proposals in one image only if explicitly requested.
3. Deliver the inspected images in recommended order with a benefit and drawback for each.
   When the task calls for a decision, show the images before asking the user. In a delegated
   session that cannot show images or ask the user, return the files and the decision needed
   to the caller so it can show them and ask. If the brief already specifies the choice,
   finish the work it authorizes without asking again.
4. Implement a chosen proposal only when implementation is in the request. Capture the real
   before and after states with dummy data in separate images. Use 600 to 700 CSS px at 2× scale
   for each changed region, or pair full screens with zoomed crops.

## Render, inspect, and deliver

- Work in a temporary folder unless a path is requested. Use local HTML and CSS, embedded
  assets, and inline SVG where a shape needs it. Use a vertical frame 600 to 700 CSS px wide by
  default, body text at least 18 CSS px, and headings near 26 CSS px.
- Choose a fresh browser session and use a viewport at least 100 px wider than the frame.
  The third viewport argument sets the pixel scale to 2×.

  ```bash
  browser_session="visuals-$$"
  agent-browser --session "$browser_session" set viewport 740 1000 2
  agent-browser --session "$browser_session" open "file://$PWD/mock.html"
  agent-browser --session "$browser_session" screenshot '#option-a' option-a.png
  agent-browser --session "$browser_session" close
  ```

  Close the browser after capture, including on failure. If agent-browser remains unavailable
  after one retry, use `playwright-cli` with its local help and report the fallback.
- Inspect the computed font size of visible text in the browser before capturing. Keep body text,
  labels, dates, and captions at 18 CSS px or larger. The 2× capture scale only changes image
  resolution. Open each PNG at phone preview width and check glyphs, clipping, overlap, and frame
  overflow. Fix and capture again until the result is readable.
- In CCV, copy PNG files to `.ccv/artifacts/` and call `preview_image` once per PNG. Keep them out of
  version control. If `git check-ignore -q` shows they are unignored, add `.ccv/` to the local
  exclude file from `git rev-parse --git-path info/exclude`. Without a preview tool, return the
  absolute PNG and source HTML paths to the user or caller.
