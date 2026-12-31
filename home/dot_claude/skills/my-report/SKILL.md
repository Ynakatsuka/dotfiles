---
name: my-report
description: >-
  Chooses the kind of a report (plan, research, audit, or experiment result) and shapes its story
  before Homeport draws the page. Read it first, instead of any generic page or document skill,
  whenever work ends in such a report or a brief names this skill (「計画書」「計画をまとめて」「調査報告」
  「監査の報告書」「実験結果の報告」). Not for Homeport Inbox notes (the `note` of `post_inbox_item`),
  explaining how something works (my-explain), a diagram alone (my-diagram), screen proposals
  (my-visual), or answers short enough for chat.
compatibility: >-
  Needs `get_report_guide` and `register_artifact` from Homeport's ccv-user-question MCP server.
  Without `get_report_guide`, the report goes in chat as Markdown.
---

# Report

You write the content as JSON; Homeport checks it and draws the page. This skill covers the choice
of kind and the story. The fields, limits, and reasons for refusal come only from
`get_report_guide`, so read them there each time.

## 1. Choose the kind

Pick the kind whose question the reader will ask.

| Kind | The reader asks |
| --- | --- |
| `plan` | What happens next, and where does it stop? |
| `research` | What is true, why, and how sure is that? |
| `audit` | What should be fixed first? |
| `experiment` | Should this result be adopted? |
| `my-explain` | How does this paper or technical report's method work, and what does its evidence establish? |

When two fit, go by what the reader does after reading: approve work (`plan`), understand a cause or
compare facts (`research`), work through a list (`audit`), or accept or reject a measured change
(`experiment`).

When none fits, write an `.html` page and register it with `handwritten`, taking the reason from
the tool's definition. A refused report is no reason to write by hand; fix the report.

## 2. Build the story first

1. Write the one sentence the reader should remember. It answers their question and becomes the
   conclusion. Drop every chapter that neither supports it nor is required by the task or the kind.
2. Order the chapters as trouble, cause, remedy, result, and skip a step the report does not have.
   A plan goes on from the remedy to its stages and branches, then cost and expected result, and
   ends with when to stop. An audit starts with what to fix first, and an experiment with whether it
   met the criteria.
3. Make each chapter heading a full claim: 「待ち時間の8割は索引の欠落が原因」, not 「原因」. Read the
   headings alone from top to bottom. If they do not tell the whole story, fix them before going on.
4. Show each claim with the one figure or table that proves it, and compare things in a table. Use
   the figures in the guide first; make a picture with `my-diagram` only when none of them fits.
5. Give what got worse the same prominence as what improved: before → after, in the same unit and
   detail. Put only what could change the decision in the conclusion too. Name what was not measured.
   Follow `$HOME/.local/share/homeport-writing/references/fair-comparison.md`.
6. Leave out how you investigated and what you tried. Put details that few readers need, such as how
   a number was measured, in the appendix, but never a fact that could change the decision.
7. Use plain words and explain a technical term where it first appears. Replace labels you made up
   with what they stand for.
8. Ask nothing on the page. Put questions to the user through the question tool.

These rules follow the Digital Agency of Japan's design system (contents first, tables for
comparison, nothing important folded away) and the consulting practice of leading with one answer
and grouping the support under it.

## 3. Write and register

1. Call `get_report_guide` with the kind and write the JSON it describes, in the reader's language.
2. Save it in the project as `.ccv/artifacts/<kind>-<slug>.json` unless the task names a path. In a
   Git repository, if `git check-ignore -q <path>` fails, add `.ccv/` to the file printed by
   `git rev-parse --git-path info/exclude`. Never commit the report.
3. Compare every number, negation, and degree of certainty with its source. Do not turn a result the
   source calls inconclusive into a pass or a fail. Where the source is silent or contradicts itself,
   say so on the page; if a field still needs a value, say beside it that the source gives none. When
   a recommendation is yours and not the source's, word it as your judgment and give the reason.
4. Pass the path to `register_artifact`. If it is refused, fix every listed problem and register
   again. Shorten the wording or move details to the appendix; never drop or soften a bad result to
   pass. To update a report, register the same file with the `artifactId` the tool returned as an
   argument, not in the JSON.
5. Reply with the conclusion, anything that needs attention, and the returned link in about three
   lines.

If `get_report_guide` is unavailable, give the same story in chat as Markdown and create no HTML
file unless the user asks for one.
