# CI checks for past regressions

## Set the denominator

Record the baseline checks and runtime. Mine fix, revert, hotfix, and regression commits with git log.
Include past bug issues and merged fixes when gh is authenticated and read access is permitted,
plus relevant postmortems and changelogs. Deduplicate. Cover all history or declare a cutoff for
large histories (about 200 bug commits or more). Record the counts searched and excluded.

Fix the criteria before scoring. Include behavior, security, data, contract, script, build, and
config failures. Exclude cosmetic edits, new features, and refactors without a failure. Split large
histories by period or area among read-only workers when permitted. Record each bug in scratch
JSON Lines with stable identifier, commit, date, area, cause class, coverage, check and proof.

Count an existing check only if it still runs in the real verification entrypoint and demonstrably
catches the failure class. Exclude one-off tests introduced with that bug's own fix. Keep unverified
cases out of the numerator. If no bugs qualify, report 対象なし.

## Add a check only when it earns its place

Rank uncovered classes by count and severity. Try types or schemas, existing lint, structural
invariants, then behavioral tests at the real contract. Add a check directly only when it uses the
existing toolchain, makes a local reversible change, and needs no public contract or sweeping
refactor. Propose the rest with the target bugs, design, current violations if measured,
prerequisites, and risk.

Wire each check into the real verification entrypoint. Reject checks tied to one historical file,
symbol, or formatting quirk and checks that require suppressions, hide failures, or generate false
positives. Add positive and negative self-tests for custom checks. Confirm the check passes on HEAD,
measure its runtime cost, and verify it fails for the expected reason on the buggy state and passes
on the fixed state. Unrelated diagnostics and startup or configuration errors are unverified.

For file-level checks, use git show <sha>^:<path> in scratch space with the candidate config. For
builds and multi-file checks, use a separate temporary detached worktree at the pre-fix commit.
Use HEAD with the production fix reverse-applied if older code cannot build, or a minimal
reproduction if the original code is gone. Bring over only the check and its setup. Leave the user's
branch and stash alone and remove the temporary worktree afterward. Inspect historical code before
executing it. Run it without production credentials, network access, or writes to shared state,
or restrict verification to static checks and report anything left unverified.

Record the proof method and matching diagnostic per bug. Revert or refine a broken or ineffective
check. Recompute (existing catches + new catches) / eligible bugs. Continue toward the user's
target (default 90%) while qualifying checks remain. Stop when the remaining checks are proposals,
brittle, too costly, or impractical to automate.

## Report

Use the normal audit delivery, with .ccv/artifacts/guardrails-<repo>-<YYYYMMDD>.json when available.
The findings are the unimplemented proposals and the uncovered classes, or the added checks marked
修正済み when none of those remain.
Include the scope and excluded count, baseline → after coverage and check runtime, proposed coverage,
unpreventable count, why the search stopped, and the issues needing attention. List added checks
with identifiers, kind, location, entrypoint, bugs and proof, check result, and runtime change.
List unimplemented proposals with prerequisites and risks, plus uncovered classes and unverified
areas with reasons. Report time and added rules, files, or configuration beside coverage gains
using $HOME/.local/share/homeport-writing/references/fair-comparison.md.
