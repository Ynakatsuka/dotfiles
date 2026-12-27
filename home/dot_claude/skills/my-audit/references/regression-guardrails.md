# Past-bug CI guardrails

Mine past bugs and regressions from repository history and hill-climb simple, durable CI checks (types, lint rules, schemas, invariants) until you prevent as many past breakages as cleanly possible (default target: 90%).

In `SKILL.md` step 1, also record the baseline runtime of the verification commands so added CI cost is reported as before → after.

## 1. Build the past-bug corpus

Collect real past breakages before changing any code:

- Mine `git log` for fix, revert, hotfix, and regression commits. When `gh` is available and authenticated, also inspect closed bug issues and merged bug PRs (read-only) and deduplicate them against commits; include repo postmortems or changelog bug entries if present.
- Cover the full history by default. For large repositories (more than about 200 bug commits), bound to an explicit recent window (for example the last 12 months or the latest 200 bug commits) and record the cutoff and total commits scanned.
- Fix inclusion rules up front and never drop valid bugs later to raise the score: include behavioral bugs, regressions, crashes, security fixes, broken scripts/builds/configs, and data or contract breakages; exclude pure typos, copy edits, feature additions, and refactors with no failure (report the excluded count).
- For large histories, split by time slice or area across read-only subagents. Write one scratch JSONL file under `$TMPDIR` with one object per bug:

```json
{"id": "B-001", "commit": "<sha>", "date": "YYYY-MM-DD", "area": "...", "root_cause_class": "...",
 "status": "uncovered", "guardrail": null, "proof": "none", "note": "..."}
```

- Classify bugs already prevented by existing general CI, type, lint, or invariant checks as `covered-existing` only when the check is still active in `HEAD`'s CI or verification entrypoint and confirmed to catch the bug. Do not rely on an older commit message alone (rules can later be disabled or exclude paths), and do not count a one-off regression test added in the bug's own fix commit as a class guardrail, because it would not have prevented the bug before it shipped. Leave unverified items out of the prevented numerator and report them explicitly.
- If `in_scope_bugs` is 0, skip hill-climbing and report the scanned window, excluded count, and prevention coverage as `対象なし`.

## 2. Prefer simple, durable guardrails

Cluster uncovered bugs by `root_cause_class` and rank clusters by bug count × severity. For each cluster, pick the simplest guardrail that catches the whole failure class rather than one historical diff:

1. **Types and schemas**: stricter compiler or typechecker flags, narrower types, exhaustive checks, config or data schema validation.
2. **Built-in lint and static rules**: enable rules already provided by the repository's configured linters and analyzers (for example Ruff, ESLint, ShellCheck, clippy).
3. **General AST or structural checks**: AST rules (`ast-grep`, custom lint rules) or repository-wide invariant checks (cross-file sync, permissions, CLI contracts).
4. **Behavioral or contract tests**: only when static and structural checks cannot express the invariant, written at the real behavioral seam across the general contract.

Apply a durability gate before keeping any guardrail. Reject or redesign it if:

- it matches one historical symbol, file name, or formatting quirk and would break on a harmless refactor;
- it produces false positives on `HEAD` or requires inline suppressions (`type: ignore`, `eslint-disable`, etc.) or silent fallbacks to pass;
- it is not wired into the repository's actual CI or verification entrypoint;
- for custom rules or scripts, it lacks a minimal positive and negative self-test proving the rule itself will not silently stop firing as the codebase evolves.

## 3. Hill climb and prove every catch

Target **90%** of in-scope past breakages (or the user's target), treating 90% as a ceiling to climb toward rather than a quota to fake. Expect diminishing returns once clean static and structural classes are covered.

Repeat until the target is met or no uncovered cluster passes the durability gate:

1. Take the highest-leverage uncovered cluster and design one guardrail.
2. **Implement directly** only when all hold: it uses the existing toolchain (no new production dependencies or unapproved external tools), requires no public contract change or sweeping refactor, stays local and reversible, and leaves `HEAD` clean without hiding existing bugs. Otherwise add a concrete proposal to the review list (rule/check design, bugs it would catch, current `HEAD` violation count if measured, prerequisite, and risk) and move to the next cluster.
3. **Prove the catch empirically** before marking any bug `covered-new`:
   - Confirm the guardrail passes on `HEAD` alongside the relevant baseline checks, and measure the verification runtime delta.
   - Confirm the guardrail itself runs and fails with the specific rule, diagnostic, or assertion targeting the bug on the buggy state, and that the diagnostic disappears on the fixed state. Never count tool startup errors, missing dependencies, config mismatches, or unrelated diagnostics as a catch; mark those unverified instead.
   - Never switch branches or stash in the user's working tree. For file-level static, lint, or AST checks that do not depend on repository-wide imports, run the check with the candidate config against `git show <sha>^:<path>` in `$TMPDIR`. When repository config, imports, multi-file types, invariants, or tests matter, use a temporary detached `git worktree` at `<sha>^` (or at `HEAD` with the fix commit's production hunks reverse-applied when older commits cannot build with the current toolchain), apply the candidate guardrail's rule, config, and test files into that worktree, run the check there, and remove the worktree right after. Use a minimal repro only when the original code was deleted or replaced.
   - Before executing build scripts or tests from historical commits (especially security fixes), inspect them for side effects and run without production credentials, external network access, or writes to shared state; if safe isolated execution is not possible, stick to static checks or record the bug as unverified.
   - Record the proof method (`pre-fix-commit`, `reverse-applied-fix`, or `minimal-repro`) and matching rule/diagnostic per bug; never count an untested guess as covered. If the check breaks `HEAD`, misses the historical bug, or adds noisy false positives, revert it and refine or drop it.
4. Recompute coverage (`(covered-existing + covered-new) / in_scope_bugs`, or `対象なし` when `in_scope_bugs` is 0) and continue.

Stop honestly when every remaining cluster is either proposed for review, genuinely non-automatable (external outages, product judgment, one-off requirements), or reachable only with brittle or slow checks.

## 4. Report

Follow `$HOME/.claude/skills/my-decision-note/references/fair-comparison.md` so coverage gains appear alongside added check runtime (`before → after`), added rules/files/config complexity, and any unmeasured items (`未測定`).

Write in Japanese with these parts:

1. **達成率と件数のまとめ**: scan window and commits/PRs checked, in-scope past bugs (and excluded count), prevention coverage (`既存CI → 新規追加後`, plus proposed coverage and unpreventable count), verification runtime (`変更前 → 変更後`), and why hill-climbing stopped.
2. **先に見てほしいこと**: baseline failures, high-leverage guardrails waiting for approval (new tools, strict-mode rollouts, refactors), and high-severity unpreventable classes; omit when none.
3. **追加したガードレール**: ID, kind (型 / lint / 構造検査 / テスト), file or config location, CI entrypoint, prevented bugs (commit/PR IDs and proof method), check command and result, and runtime delta.
4. **レビュー用リスト（未実装の提案）**: ID, 領域, kind, target bug cluster (commit/PR IDs), proposed check, prerequisite or `HEAD` violation count, and risk (ready for `SKILL.md` step 5 when the user asks for PRs).
5. **防げなかった過去バグと制限**: uncovered clusters with concrete reasons (自動化不可 / 脆い検査になる / 対象期間外), plus unchecked history or tools not run.

Deliver as `SKILL.md` step 4 describes, reusing the styles of `assets/report.html`: when an HTML artifact tool is available, save as `.ccv/artifacts/guardrails-<repo>-<YYYYMMDD>.html`, verify 1440 px and 390 px widths with no options or questions in the HTML, register with kind `work` as `<repo> 再発防止ガードレール監査 YYYY-MM-DD`, and reply in chat with counts/coverage, attention items, and the link.
