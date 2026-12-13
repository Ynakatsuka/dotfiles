---
name: my-decision-note
description: >-
  Attach a full-width, phone-safe, styled HTML note to a Homeport Inbox item so the user can
  decide without opening the details: the direct answer first, images or diagrams, a table of
  checks with colored results, what remains, and links. Use by default before posting any
  confirmation or decision to the Inbox with post_inbox_item, such as a pull request
  verification or a design fork, and when the user says "判断ノート", "decision note", or
  "Inbox にノートを添えて". Do NOT use for simple yes-or-no confirmations that a one- or two-line
  summary settles, progress reports, records that need no decision, or standalone HTML reports
  and dashboards.
compatibility: >-
  Needs the ccv-user-question MCP server with register_artifact and post_inbox_item (Homeport).
  Rendering checks need agent-browser on PATH. The Japanese pass uses Antigravity CLI (agy) and
  the my-japanese-editor skill; without them the note is posted unpolished and the report says so.
---

# Decision Note

## 1. Decide whether to write one

Attach a note by default to every item that asks the user to confirm or decide something.
Typical cases: verifying a pull request before merge, choosing between designs, accepting a risky
migration, or anything that needs images or several checks as evidence.

Skip the note and post the item alone only when one of these holds:

- The item is a simple yes-or-no confirmation that the title and a one- or two-line summary
  fully settle.
- The item is a progress report or a record that needs no decision.

## 2. Read the style preferences

Read `references/style.md` and the 「文章」 section of `references/design-principles.md` before
writing every note. The style lines override the defaults below when they conflict.

`assets/note.html` and `references/design-principles.md` are also the base for long
explanations in the `my-diagram` skill. Change them here only, and keep both uses working.

## 3. Write the note

Copy `assets/note.html` to `.ccv/artifacts/decision-<topic>.html` under the current project
directory. Do not commit it; when `git check-ignore -q <note>` fails in a Git repository, add
`.ccv/` to `.git/info/exclude`.

Write for a 390 px phone screen and include only what the user needs to understand and decide:
no history, no account of how you investigated, no list of things you tried. Fill the sections
in the template's order, keep each section after the conclusion under its own `h2` heading that
names its content, write short paragraphs of one topic each, and delete sections with nothing to
say:

1. **Tags**: the kind (`PR の検証`, `設計の判断`, and so on) and the target (repository and pull
   request number, or the component). Two tags at most.
2. **Heading**: the topic of the decision, in one line with a subject and a verb.
3. **Conclusion**: one or two sentences in the emphasized box, starting with the direct answer
   to the user's question, then your recommendation and the single fact it rests on. When the
   note summarizes a working session's reply, first check that the reply actually answers the
   question; if it does not, do not post the note.
4. **Images**: before-and-after screenshots for visible changes, or a diagram (inline SVG) for a
   flow or structure. Make and size them as `references/style.md` sets, embed each screenshot as
   a `data:` URI (JPEG or WebP) so the file stays well under the 5 MiB artifact limit, and
   describe each in `alt`. The template shows a pair side by side on a PC and stacks it on a
   phone.
5. **Reasoning** (optional): a prose section from the template when the decision needs a short
   explanation that the images and checks do not give.
6. **Checks**: one row per check with a result class: `ok` (合格), `warn` (注意), `ng` (失敗),
   or `skip` (未確認). Keep the result word; the icon and color only reinforce it. Put the count
   per result in the caption, and name the command or view under a check when the user may want
   to repeat it.
7. **Remaining**: limitations, follow-ups, and risks that stay after approval.
8. **Links**: the pull request, CI run, or design document, with full `https://` URLs. Use the
   destination's name as the link text, never 「こちら」 or 「詳細」.

The Inbox decision view shows the note in its left column and the question and options in an
answer column on the right. Never add a 「決めること」 or 「選択肢」 section, options, questions,
「決めていただきたいこと」, or a call to action to the note: choices written in HTML cannot be
tapped. Put every choice in the `options` of `post_inbox_item`, or ask it with the agent's
question tool (AskUserQuestion in Claude Code) in a working session. Write in plain words in the
user's language, use no network resources, and keep it within the length that
`references/style.md` sets.

Keep the layout fluid and full width: never put `max-width` on `body` or `main`. The left column
is the screen width minus the 360–420 px answer column on a PC (about 900 px) and the full
390 px on a phone. When the note has images or a wide table, render it with a headless browser
as in the `my-mock` skill at 900 px and 390 px wide; confirm it fills the width and that
`document.documentElement.scrollWidth` equals the viewport width at both, and fix any overflow
before posting.

Keep the template's type sizes, spacing, and colors. Before changing the template or adding an
element it lacks, read `references/design-principles.md` and keep its contrast and
not-by-color-alone rules.

## 4. Polish the Japanese

Follow `references/gemini-polish.md`: send the heading, conclusion, and section text to Gemini
through agy, compare the result with the original for changed facts, numbers, and identifiers,
and put the accepted text into the note. When agy fails, keep your text and state in your report
that the note was not polished and why.

## 5. Register and attach

1. Call `register_artifact` from the `ccv-user-question` MCP server with the note's path and a
   short name. It returns `artifactId` and a link of the form
   `/api/projects/<projectId>/artifacts/<artifactId>/html`; take `projectId` from that link.
2. Call `post_inbox_item` with the usual title, summary, options, and recommendation, and add
   `{"type": "artifact", "projectId": "<projectId>", "artifactId": "<artifactId>", "label": "判断ノート"}`
   to `attachments`. Keep the title and summary sufficient on their own; do not copy the note
   into `body`.
3. When the note changes after posting, edit the file, call `register_artifact` again with the
   same `artifactId`, and update the item by reusing its `fingerprint`.

## 6. Grow the style preferences

When the user's answer, clarification, or change request comments on how a note looks or reads
(length, order, images, tables, wording), update `references/style.md` before continuing:

- Add one dated line, `- YYYY-MM-DD: <preference>`, or rewrite the existing line it contradicts
  and update its date. Keep one line per preference; do not record one-off content choices.
- Edit the source of truth. When `chezmoi source-path <file>` succeeds for the deployed
  `style.md`, edit that source file and apply it with `chezmoi apply <file>`; otherwise edit the
  file in place. Tell the user what line changed; commit only when asked.
