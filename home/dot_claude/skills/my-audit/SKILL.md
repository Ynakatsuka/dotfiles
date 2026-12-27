---
name: my-audit
description: >-
  Read the whole project, find what is broken, inconsistent, inefficient, or no longer needed
  with evidence for each finding, fix only what is certain, and list the rest for review; when
  asked afterward, fix the review list as one PR per area. Also runs dedicated audits:
  post-quantum crypto inventory, agent-facing docs audit with ablation, read-only security
  log review, and past-bug CI guardrail hill-climbing. Use for "全体監査", "棚卸し",
  "プロジェクト全体を見直して", "audit the project", "新モデルが出たので見直し", "耐量子", "PQC",
  "RSA や楕円曲線の洗い出し", "セキュリティログ調査", "不審なアクセスを調べて",
  "エージェント向け文書の監査", "AGENTS.md やスキルを削って", "過去バグからCIチェック",
  "再発防止ガードレール", "リグレッション防止CI", "regression guardrails", and audit follow-ups
  such as "レビュー物も全て修正", "全部直して PR に", "番号順に ready にして CI を通して",
  or when run unattended after a new model release. Do NOT use for reviewing a PR or diff
  (my-pr / code-review), investigating one specific bug (my-diagnose), or updating model IDs
  (my-update-models).
compatibility: >-
  Reports as a self-contained HTML artifact when an HTML artifact registration tool is available
  (register_artifact from the ccv-user-question MCP server); otherwise reports in chat. The
  1440 px and 390 px render check uses agent-browser or Playwright when installed.
---

# Audit

Inventory the current repository, fix only what is certain, and list everything else for review. During the audit, never ask questions: when a point needs a decision, put it in the review list. Run to the end even when unattended.

## Dedicated modes

When the request matches one of these, read the reference first. Its scope, constraints, and output replace the generic steps 2–4 where they differ; steps 1 and 5 still apply. Deliver its report as step 4 describes (where to save, width check, chat reply), reusing the styles of `assets/report.html`.

| Request | Reference |
|---|---|
| Find RSA, elliptic-curve, or Diffie-Hellman use and plan post-quantum replacements (耐量子, PQC) | `references/pqc-inventory.md` |
| Audit agent-facing text (AGENTS.md, skills, rules, design docs), convert rules to checks, and prove what earns its context | `references/agent-docs-audit.md` |
| Review security logs of a server or public domain for a period | `references/security-log-audit.md` |
| Mine past bugs and regressions from history and hill-climb simple, durable CI guardrails (types, lint, invariants) toward 90% prevention coverage | `references/regression-guardrails.md` |

## 1. Prepare

- Read `AGENTS.md`, `CLAUDE.md`, and `README*`; run `git ls-files` to learn the layout and stack.
- Run `git status --short`. Existing uncommitted changes belong to the user: do not edit, stage, or revert them. Edit only files that no pre-existing change touches.
- Work in the current branch's working tree. Create no branch; commit or push only if the user asked.
- Find the project's verification commands (tests, lint, types, build, repo-specific checks) and run them first to record the baseline. A failing baseline is a finding.

## 2. Find

Report a finding only with a location and evidence: command output, a reference search (`rg` for callers, imports, or mentions), or git history (for recurring bugs or reverts). Drop guesses.

- **Broken**: failing tests, lint, type checks, or builds; dead links; missing references or imports; invalid config; scripts that cannot run; CI definition errors.
- **Inconsistent**: conflicting names, conventions, versions, or config values; docs that disagree with the implementation; one thing written several ways; duplicated settings.
- **Inefficient**: duplicated logic; slow or redundant processing or tests; unused dependencies; repeated manual steps; recurring bugs or reverts in recent git history that a simple type, lint, or CI check would catch.
- **Unneeded**: unreferenced files, functions, dependencies, or settings; workarounds whose reason has ended; old model IDs or version-pinned workaround code; expired TODOs.

For a large repository, split by area across read-only subagents and have each return findings with evidence. The main agent merges them, removes duplicates, and re-checks the evidence of any suspicious finding before use.

## 3. Fix

Fix a finding only if all of these hold:

- The evidence is confirmed.
- The impact is local and reversible.
- No public contract changes (API, CLI, config key, or a name used elsewhere).
- The relevant checks pass after the fix.

When in doubt, list it instead. Always list rather than fix: production dependency changes, irreversible deletions, external writes, and changes to existing fallbacks.

Apply fixes one at a time, serially, and run the relevant check after each. If a check fails because of your change, revert that change and list the finding.

## 4. Report

Write in Japanese. The report has these parts, in this order:

1. **件数のまとめ**: counts of fixes, review items by 観点, and unchecked areas, plus the baseline result.
2. **先に見てほしいこと**: baseline failures, items waiting for a decision, and high-risk items; omit when none.
3. **修正した項目**: ID, location, what changed, and the check command with its result.
4. **レビュー用リスト**: per item, ID, 観点 (壊れている / 一貫性 / 非効率 / 不要), 領域 (directory or subsystem), 場所, 証拠, 推奨 (the proposed fix), and リスク.
5. **確認できなかった範囲と制限**: areas not read, checks not run, and the baseline state.

Report the list and the covered scope even when nothing was fixed. Choose the delivery by what the environment provides:

**HTML artifact**, when a tool that registers a local HTML file as an artifact is available (for example `register_artifact` from the `ccv-user-question` MCP server):

1. Copy `assets/report.html` and fill it as its comments describe; delete sections with nothing to say. Keep it self-contained: inline CSS only, no scripts, no network resources. HTML-escape every quoted path, command output, and message. Write file locations as `<code>path:line</code>` text, never `file://` links; link only `https://` URLs. Keep the layout fluid and full width: never put `max-width` on `body` or `main`. Never write options, questions, or 「決めていただきたいこと」 in the HTML, because they cannot be tapped there; ask each pending decision as Inbox options (`post_inbox_item`) or with the agent's question tool (AskUserQuestion in Claude Code) after registering.
2. Save it as `.ccv/artifacts/audit-<repo>-<YYYYMMDD>.html` under the project directory, because the tool accepts only files inside the project. In a Git repository, run `git check-ignore -q` on that path; when it fails, add `.ccv/` to `.git/info/exclude`, never to a tracked file such as `.gitignore`. Never stage the report.
3. When a headless browser is available, open the file at 1440 px and 390 px wide; confirm it fills the width at 1440 px and that `document.documentElement.scrollWidth` is 390 or less at 390 px, and fix any overflow before registering. Wide tables scroll inside their `.scroll` frame, never the page.
4. Register it with kind `work` and a name such as `<repo> 監査 YYYY-MM-DD`.
5. Reply in chat with only about three lines of counts, the items in 先に見てほしいこと, and the returned link. Do not repeat the lists in chat.

**Chat**, when no such tool is available: give the same parts in Markdown, with the review list as a table, and create no report file in the repository.

## 5. After the audit

Run this only when the user asks to act on the review list, for example "レビュー物も全て修正", "不要なものは全て削除してよい", "程よい粒度で PR に", or "番号順に ready にして CI を通す". The user's words set the scope: "全て" covers every listed item, and permission to delete covers items marked 不要. Before starting, collect every item that the request does not already approve and that still changes a public contract, a production dependency, production data, or an external service. Ask about them in one question, together with how far to go (draft PR, ready, merge, deploy) if that is unstated, and continue with the rest meanwhile. Do not ask again about an approved scope at later steps. Ask again only for something the approval does not state: a major version, a breaking change, cost, data deletion, a check failure you cannot fix, or a change that differs from what was approved.

1. **Package**: Split the review list into work packages by 領域, each small enough to review as one PR, with no file shared between packages. Number the packages and order dependent ones after their prerequisites.
2. **Shared rules file**: Before starting any package, write one rules file outside the repository (for example under `$TMPDIR`) that every worker reads first. It states:
   - prohibitions: no merge, no deploy, no production writes, no secrets, no files owned by another package, no push to the default branch;
   - the check commands and the baseline result from step 1;
   - start from the latest default branch (`git fetch`, then branch from `origin/<default>`) and re-verify each item's evidence there before changing it; drop items already fixed or no longer reproducible and report them;
   - the report each worker returns: item IDs done or dropped, files changed, check commands and results.
3. **Fix per package**: Give each package its own worktree and type-prefixed branch from the latest default branch, then fix, run the checks, commit, push, and open a draft PR whose body lists the item IDs, evidence, and checks. Packages may run in parallel subagents because they share no files; the main agent reviews each result and re-runs the checks before reporting.
4. **Ready in order**: When the approved scope includes ready, take the PRs in their numbered order: update the branch onto the latest default branch, mark it ready, wait for CI, fix failures, and resolve automated review comments before moving to the next. Checks skipped on draft PRs do not count as passed.
5. **Final operations**: Merge, deploy, or apply to production only when the request or an approval explicitly covers that operation. In a repository with team review, the same applies to marking a PR ready. Approval to merge does not cover deploying. Before a deploy, check running production jobs read-only and stop to report if the deploy would interfere.

Report each package with its PR URL, item IDs, and check results; then items dropped on re-verification and items waiting for a decision. Use the step 4 delivery: in HTML, keep the template's 作った PR section and add it to the table of contents, drop the audit sections, and register it as a new artifact named `<repo> 監査の PR YYYY-MM-DD`. Ask any decision not yet asked as options, not in the HTML.
