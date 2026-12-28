# Long HTML explanations

1. Read `$HOME/.local/share/homeport-writing/references/style.md` and the 「構成と部品」 and
   「文章」 sections of `$HOME/.local/share/homeport-writing/references/design-principles.md`.
   Apply their width, image, heading, and choice rules. The length limit for Inbox notes does
   not apply.
2. Copy `$HOME/.local/share/homeport-writing/assets/note.html` to
   `.ccv/artifacts/explain-<topic>.html` and keep the template's styles. Use 「解説」 for its kind
   label. Name the system or component, and put the question and a short answer in the heading
   and emphasized box.
3. Use one `h2` per part. Embed its diagram in `.figure` as a `data:` URI with an `alt` and explain
   callouts in `ol.steps`. Omit before-and-after images and checks unless reporting verified
   behavior. Put inferences and unknowns under 「残っていること」. Use HTTPS links and mark
   source files as `<code>` in prose.
4. Polish the draft with Gemini following
   `$HOME/.local/share/homeport-writing/references/gemini-polish.md`. Apply the same sending limits
   and exceptions as `my-japanese-editor`. Polish locally and report the reason when Gemini cannot
   be used under those rules. Compare facts, numbers, and identifiers with the original.
5. Render at 900 px and 390 px and check `document.documentElement.scrollWidth` equals the
   viewport width at both sizes. Keep the HTML out of Git. In CCV, use `register_artifact`
   and return its link and a short summary. Without that tool, return the HTML path to the
   user or caller. Keep decisions out of the HTML; ask the user separately or return them
   to the caller.
