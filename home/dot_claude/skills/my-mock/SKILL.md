---
name: my-mock
description: >-
  Show UI, screen, and layout design proposals as mock images: build a throwaway HTML mock,
  render it to PNG with a headless browser, and display the image with a one-line trade-off per
  option. Use when proposing or comparing designs, layouts, or screen structures, and when the
  user says "デザイン案", "モック", "UI 案", "画面設計", "レイアウト案", "ワイヤーフレーム",
  "mockup", or "wireframe". Do NOT use for implementing or fixing UI code, bug fixes,
  before-and-after screenshots of a finished change, or charts and dashboards of real data.
compatibility: >-
  Needs agent-browser on PATH (playwright-cli as fallback) and a local Chromium. Works offline.
---

# UI Mock Images

## 1. Decide the options

- Settle the screen, the target viewport, and what the options must differ in. Propose two or
  three options that differ in structure, not only in color. Make one option when the user asked
  for a single design.
- Make every image readable on a phone without zooming: Homeport Inbox shrinks an image to
  about 360 px wide. Use one frame per option, CSS width 600 to 700 px and taller than wide
  (default `640x960`), body text 18 px or larger, and headings near 26 px.
- For a mobile screen, use `390x844` or the product's real mobile viewport. For a desktop screen,
  do not show only a full 1440 px page: draw the part that differs at the frame size above, or
  make two images, the whole screen and a zoomed crop of the changed part.

## 2. Write one HTML file

- Copy `assets/compare.html` as `mock.html` in `/tmp/mock-<topic>/` outside the repository, unless
  the user names a place. Keep one `<section class="option">` per option, title each
  `A: <name>`, and set `--frame-w` and `--frame-h` to the frame size. The template already sets
  18 px body text and 26 px option titles.
- Fill each `.frame` with inline HTML and CSS: realistic labels and sample data in the user's
  language, real controls drawn plainly, no lorem ipsum. Size content relative to the frame, not
  the browser window, so every option is judged at the same viewport.
- Use no network resources: no CDN fonts, scripts, or images. Draw icons with text or inline SVG.
- Keep it fast and disposable. Do not write the mock into the application's code or add packages.

## 3. Render the PNG

Rendering a local file is not website browsing; run the headless CLI directly.

```bash
cd /tmp/mock-<topic>
agent-browser --session mock set viewport <frame-width + 100> 1000 2
agent-browser --session mock open "file:///tmp/mock-<topic>/mock.html"
agent-browser --session mock screenshot '#option-a' option-a.png
agent-browser --session mock screenshot '#option-b' option-b.png
agent-browser --session mock close
```

- Render one PNG per option; the third `set viewport` argument is deviceScaleFactor 2. The
  element screenshot captures the whole option even beyond the viewport height.
- Make a sheet with options side by side only when the user asks for one; shrunk to phone width,
  its text cannot be read.
- When agent-browser fails after one retry, report the error and use `playwright-cli` instead,
  following its own guide from `playwright-cli --help`.
- Open the PNG and check it yourself before showing it: no clipped text, no missing glyphs, no
  overflow outside a frame. Fix the HTML and render again until it is clean.

## 4. Show the result

- In CCV, when the `ccv-user-question` MCP server is available, call its `preview_image` once per
  option PNG before the final response. It rejects paths outside the current project
  directory, so first copy the PNG to `.ccv/artifacts/` under that directory and pass that path.
  When `git check-ignore -q` fails for the copy in a Git repository, add `.ccv/` to the file that
  `git rev-parse --git-path info/exclude` prints.
- Elsewhere, give the absolute PNG path, and the HTML path for interactive viewing.
- Under the image, list the options with the recommended one first, each in one line:
  `A: <name> — 利点: … / 欠点: …`.
- Ask for the choice with the agent's question tool (AskUserQuestion in Claude Code), or as
  options of the Inbox item in Homeport, recommended first. Do not put the question or a choice
  form in the mock HTML; choices there cannot be tapped.
- After the user chooses, implement only the chosen option, in the project's own stack.
- Take before-and-after screenshots of the finished change the same way: one image per state,
  600 to 700 px CSS wide at deviceScaleFactor 2, cropped to the changed part or paired with a
  zoomed crop.
