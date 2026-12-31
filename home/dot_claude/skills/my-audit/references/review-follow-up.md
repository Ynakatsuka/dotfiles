# Act on an audit review list

Use only after the user asks to act on the list. An instruction covering all items, or granting
deletion of items marked 不要, authorizes that stated scope. Collect outstanding public contracts,
production dependencies or data, external writes, and any unspecified publishing stage in one
question. Continue the approved work meanwhile. Reopen approval only for uncovered changes such
as a major version, breaking change, cost, deletion, an unresolved check failure, or a material
difference from the authorized scope.

1. Group items by area into reviewable PRs with no overlapping files. Number the work packages
   in dependency order. Put the shared rules and baseline checks in one file outside the repository
   that every worker reads. Prohibit production writes, secrets, changes to other packages' files,
   direct pushes to the default branch, and merging or deploying as part of a package.
2. Fetch and make a separate worktree and type-prefixed branch per package from origin/<default>.
   Recheck every item's evidence on that base, dropping changes that are already fixed or no longer
   reproducible. Fix and verify the remaining items. Within the authorized publishing scope, commit,
   push, and create a draft PR with the item identifiers, evidence, and checks. Workers can run
   independently when delegation is permitted. Review each package and rerun checks centrally.
3. When the user authorizes marking PRs ready, take them in order. Update onto the latest default
   branch, mark ready, wait for CI, fix failures, and resolve automated review comments before the
   next package. A skipped draft check does not count as a pass. Follow explicit team-review rules.
4. Merge, deploy, and apply to production only if each operation is separately authorized. Before
   deploying, inspect running production jobs read-only. Stop and report if deployment would
   interfere.

Record the PR URLs, item identifiers, files changed, check commands and results, dropped items and
why, and unresolved decisions. Use the usual audit delivery with the handled items as the findings
and a chapter that lists the PRs in a table. Register it as a new artifact named
<repo> 監査の PR YYYY-MM-DD. Ask about decisions that still need user input separately from the
report.
