# When reproduction is difficult

- For an intermittent bug, loop or parallelize the trigger, stress the relevant resource, or narrow
  the timing window in an isolated environment. Record failures per attempt and the exact input
  and conditions. Use the same check to test a candidate cause and to verify a fix.
- Prefer a debugger or REPL for a targeted probe. Add temporary logging only around a stated
  prediction and clean it up after the run. For performance, use a timing harness, profiler, or
  query plan and report the baseline conditions with the result.
- If only the user can trigger the failure, copy the bundled template to a temporary directory,
  edit the instructions and captured fields, and run `bash <temp-dir>/hitl-loop.template.sh` in a
  terminal the user can operate. Use the resulting `KEY=VALUE` lines as inputs to the diagnosis.
  The checked-out source file is `scripts/executable_hitl-loop.template.sh`; chezmoi deploys it as
  `scripts/hitl-loop.template.sh`.
- If the loop still cannot run, list the attempts. Ask for the specific environment, redacted HAR,
  log dump, core dump, timestamped recording, or permission for temporary production instrumentation
  needed to make progress. Continue independent checks while waiting.
