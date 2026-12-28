---
name: my-design
description: >-
  Applies 10 UI quality principles when building, refining, designing, or reviewing screens and
  HTML/CSS/frontend components (「画面を直して」「UIを直して」「見た目を整えて」「画面実装」「UIレビュー」「デザイン案」).
  Load passively before editing or reviewing any user-facing screen layout, styling, or UI copy.
  Not for backend or API bugs, data processing, CLI scripts, tests, prose-only editing, or taking
  screenshots alone.
---

# UI Quality Principles

Apply all 10 principles below when building, refining, designing, or reviewing a screen. Fix violations directly in the target UI or proposal without switching to separate mockup or diagram workflows.

1. **No fake photos**: Flag any SVG illustration, CSS shape or gradient, emoji, or generic placeholder box standing in for a real photograph. Use a real photograph; when none is available, omit the photo area or use a plain text or initials block instead of drawing a substitute.
2. **No sparkle icons**: Flag any four-pointed star, `Sparkles` icon, or `✨` next to headings, buttons, badges, or labels. Remove it, or replace it with plain text or a functional icon that directly represents the action.
3. **Unify date and number formats**: Flag mixed date patterns (such as `2026/12/28` alongside `12月28日` or `Dec 28`), inconsistent decimal places or thousand separators, or mixed unit placement (`¥1,200` vs `1200円`). Pick one format per data kind (date, time, currency, count, percentage) and apply it consistently across headings, tables, cards, and zero values.
4. **Use color only for meaning**: Flag decorative accent hues, rainbow tags, colored gradients, or colored borders on elements that carry no status, primary action, or semantic category. Keep neutral UI in neutral tones and reserve color for meaning, paired with text or an icon rather than color alone.
5. **Highlight rows on hover**: Flag table rows or interactive list rows whose background does not change when a pointer hovers over them. Add a subtle background highlight on `:hover` (and `:focus-within` for keyboard navigation), and use tap feedback (`:active`) on touch-only screens without hover.
6. **Keep only one primary button**: Flag any screen, dialog, or action group where two or more high-emphasis filled primary buttons compete. Keep one primary button for the single main action and demote all other actions to secondary, ghost, or text-link styles.
7. **Remove AI words**: Flag inflated, vague phrasing (such as "Seamless", "Unlock", "Elevate", "Supercharge", or 「シームレス」「革新的」「次世代の」「最適化された体験」) in headings, helper copy, or empty states. Delete the filler and state directly what the screen shows or what the control does.
8. **Reduce nested borders**: Flag bordered cards inside bordered panels, or bordered pills, sub-boxes, and inputs stacked inside bordered rows. Keep at most one outer border per group and separate inner items with spacing, subtle surface contrast, or single hairline dividers.
9. **Keep element and page widths consistent**: Flag mismatched container widths or uneven left and right edges across headers, toolbars, cards, tables, forms, or sibling pages. Use one shared width and horizontal padding rule across sections and pages so outer edges line up vertically.
10. **Align all elements and numbers accurately**: Flag misaligned icons, labels, headers, and controls, or ragged numeric columns that cannot be scanned vertically. Align text left, right-align numbers with `font-variant-numeric: tabular-nums`, and lock inline labels, icons, and controls to a shared baseline and grid.
