---
name: my-audit
description: >-
  Read the whole project, find what is broken, inconsistent, inefficient, or no longer needed
  with evidence for each finding, fix only what is certain, and list the rest for review; when
  asked afterward, fix the review list as one PR per area. Also runs dedicated audits:
  post-quantum crypto inventory, agent-facing docs audit with ablation, and read-only security
  log review. Use for "全体監査", "棚卸し", "プロジェクト全体を見直して", "audit the project",
  "新モデルが出たので見直し", "耐量子", "PQC", "RSA や楕円曲線の洗い出し", "セキュリティログ調査",
  "不審なアクセスを調べて", "エージェント向け文書の監査", "AGENTS.md やスキルを削って",
  and follow-ups to an audit such as "レビュー物も全て修正", "全部直して PR に",
  "番号順に ready にして CI を通して", or when run unattended after a new model release.
  Do NOT use for reviewing a PR or diff (my-pr / code-review), investigating one specific bug
  (my-diagnose), or updating model IDs (my-update-models).
---

# Audit

Inventory the current repository, fix only what is certain, and list everything else for review. During the audit, never ask questions: when a point needs a decision, put it in the review list. Run to the end even when unattended.

## Dedicated modes

When the request matches one of these, read the reference first. Its scope, constraints, and output replace the generic steps 2–4 where they differ; steps 1 and 5 still apply.

| Request | Reference |
|---|---|
| Find RSA, elliptic-curve, or Diffie-Hellman use and plan post-quantum replacements (耐量子, PQC) | `references/pqc-inventory.md` |
| Audit agent-facing text (AGENTS.md, skills, rules, design docs), convert rules to checks, and prove what earns its context | `references/agent-docs-audit.md` |
| Review security logs of a server or public domain for a period | `references/security-log-audit.md` |

## 1. Prepare

- Read `AGENTS.md`, `CLAUDE.md`, and `README*`; run `git ls-files` to learn the layout and stack.
- Run `git status --short`. Existing uncommitted changes belong to the user: do not edit, stage, or revert them. Edit only files that no pre-existing change touches.
- Work in the current branch's working tree. Create no branch; commit or push only if the user asked.
- Find the project's verification commands (tests, lint, types, build, repo-specific checks) and run them first to record the baseline. A failing baseline is a finding.

## 2. Find

Report a finding only with a location and evidence: command output or the result of a reference search (`rg` for callers, imports, or mentions). Drop guesses.

- **Broken**: failing tests, lint, type checks, or builds; dead links; missing references or imports; invalid config; scripts that cannot run; CI definition errors.
- **Inconsistent**: conflicting names, conventions, versions, or config values; docs that disagree with the implementation; one thing written several ways; duplicated settings.
- **Inefficient**: duplicated logic; slow or redundant processing or tests; unused dependencies; repeated manual steps.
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

Answer in Japanese. Put a count summary first when the report is long. Create no report file in the repository.

1. **修正した項目**: location, what changed, and the check command with its result.
2. **レビュー用リスト**: a table with ID, 領域 (directory or subsystem), 観点 (壊れている / 一貫性 / 非効率 / 不要), 場所, 証拠, 提案する修正, リスク.
3. **確認できなかった範囲と制限**: areas not read, checks not run, and the baseline state.

Report the list and the covered scope even when nothing was fixed.

## 5. After the audit

Run this only when the user asks to act on the review list, for example "レビュー物も全て修正", "不要なものは全て削除してよい", "程よい粒度で PR に", or "番号順に ready にして CI を通す". The user's words set the scope: "全て" covers every listed item, and permission to delete covers items marked 不要. Ask the user before any item that still changes a public contract, a production dependency, production data, or an external service, and continue with the rest meanwhile.

1. **Package**: Split the review list into work packages by 領域, each small enough to review as one PR, with no file shared between packages. Number the packages and order dependent ones after their prerequisites.
2. **Shared rules file**: Before starting any package, write one rules file outside the repository (for example under `$TMPDIR`) that every worker reads first. It states:
   - prohibitions: no merge, no deploy, no production writes, no secrets, no files owned by another package, no push to the default branch;
   - the check commands and the baseline result from step 1;
   - start from the latest default branch (`git fetch`, then branch from `origin/<default>`) and re-verify each item's evidence there before changing it; drop items already fixed or no longer reproducible and report them;
   - the report each worker returns: item IDs done or dropped, files changed, check commands and results.
3. **Fix per package**: Give each package its own worktree and type-prefixed branch from the latest default branch, then fix, run the checks, commit, push, and open a draft PR whose body lists the item IDs, evidence, and checks. Packages may run in parallel subagents because they share no files; the main agent reviews each result and re-runs the checks before reporting.
4. **Ready in order**: When the user asks, take the PRs in their numbered order: update the branch onto the latest default branch, mark it ready, wait for CI, fix failures, and resolve automated review comments before moving to the next. Checks skipped on draft PRs do not count as passed.
5. **Final operations**: Merge, deploy, or apply to production only when the user explicitly asks for that operation. Approval to merge does not cover deploying. Before a deploy, check running production jobs read-only and stop to report if the deploy would interfere.

Report a table of package, PR URL, item IDs, and check results; then items dropped on re-verification and items waiting for a decision.
