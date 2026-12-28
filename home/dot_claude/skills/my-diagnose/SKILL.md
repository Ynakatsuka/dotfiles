---
name: my-diagnose
description: >-
  Finds the cause of a bug or slowdown whose cause is unclear, by building a repeatable check and
  testing hypotheses against it. Use when it is intermittent, hard to reproduce, or may come from
  several parts. Not for errors with an obvious cause, configuration fixes, or new features.
license: MIT
---

# Diagnose

## Reproduce the reported symptom

Start with available logs and output. Record the exact error before summarizing it, plus the time
window, command or trace ID, environment, input, and expected and actual results. Name the sources
and ranges checked. A search miss establishes only what that search covered. Name inaccessible
sources and the access needed. Production instrumentation requires explicit permission.

Build an agent-runnable pass/fail check for the exact reported symptom and run it repeatedly before
changing product code. For intermittent failures, measure and raise the reproduction rate. If only a
person can exercise the scenario, read [reproduction.md](references/reproduction.md) for the terminal
template. If reproduction is blocked, keep product code unchanged. Continue with logs, traces, or
source while they support a testable explanation. Mark the conclusion as unreproduced and name the
smallest missing capture or access that could verify it.

## Isolate the cause

When several causes remain, rank the plausible ones and give a prediction for each. Test one variable
at a time. Share the ranking early only if the user's knowledge could change it, and continue with
available checks. Probe gaps in the existing evidence and tag temporary logs with a unique
`[DEBUG-...]` prefix. For a slowdown, establish a measured baseline and bisect where possible.
See [reproduction.md](references/reproduction.md) when a repeatable signal is hard to obtain.

## Report or fix

- **Diagnosis only**: Leave product code and persistent tests untouched. Report the cause in one
  sentence, evidence and reproduction status, material alternatives ruled out, remaining uncertainty,
  and the recommended fix.
- **Fix requested**: After reproducing, write a regression test at the real call site or a seam
  that exercises the same failure. Watch it fail before the fix and pass afterward. If no correct
  seam exists, report that gap. Re-run the original reproduction and check the relevant logs for
  the original error and any replacement failure. Put the cause in any in-scope commit or PR.

Remove debug instrumentation and delete scratch prototypes or move them to a clearly marked debug
directory before reporting. Explain any material gap in the checks. If prevention needs a broader
refactor, report that separately. For a performance fix, use
`$HOME/.local/share/homeport-writing/references/fair-comparison.md` and include regressions.

Adapted from [mattpocock/skills](https://github.com/mattpocock/skills) at commit `aaf2453`.
