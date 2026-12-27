# Run multiple reviewers

Use the same full diff or chunk manifest for A (Codex simplify), B (Claude correctness),
and C (Codex correctness). Check the bundled runners, `claude`, `codex`, `jq` and `git` before
launch. Do not substitute a generic delegate or nest reviewer orchestration.

## Chunk when required

Run `bash "$HOME/.claude/skills/my-pr/scripts/split-review-chunks.sh" "/absolute/path/to/artifact.env"`.
The script packs complete files, with at most 196,608 bytes per chunk including an 8,192-byte
metadata allowance. Prefer subsystem or directory groups. Use the role prompts unchanged.
Use the manifest and completed results to confirm coverage. List every oversized file from
`MY_PR_SKIPPED_FILES` / `MY_PR_SKIPPED_FILE_SUMMARY` with its byte count and explicitly exclude
it from coverage. If every file exceeds the limit, report zero reviewed and do not launch empty
runs. The runners reject generated prompts over 393,216 bytes. A reports at most five Required
and five Recommended findings per run or chunk. Deduplicate across chunks.

## Launch and collect

Source the explicit state file in the shell call. The example uses `full`, `1`,
and `MY_PR_REVIEW_DIFF`. In a chunked review substitute the chunk ID, count and diff path from
the manifest. Use the printed output paths after the processes exit.

```bash
source "/absolute/path/to/artifact.env"
bash "$HOME/.claude/skills/my-pr/scripts/run-codex-reviews.sh" full 1 \
  "$MY_PR_SIMPLIFY_PROMPT" "$MY_PR_CORRECTNESS_PROMPT" "$MY_PR_CONTEXT" "$MY_PR_REVIEW_DIFF"
bash "$HOME/.claude/skills/my-pr/scripts/run-claude-review.sh" full 1 \
  "$MY_PR_CORRECTNESS_PROMPT" "$MY_PR_CONTEXT" "$MY_PR_REVIEW_DIFF"
```

Launch the A/C wrapper and B runner concurrently. The A/C wrapper already runs A and C in
parallel and waits for both. Account for the host's concurrency limits and report if it requires
sequential execution.

- **Claude Code:** Launch B with Bash `run_in_background: true` and A/C with `timeout: 600000`
  in the same response. Background A/C too if the task may run longer. Wait for completion
  notifications without rapid polling.
- **Codex and Gemini:** Start both calls with separate stdout/stderr paths under
  the artifact directory. Keep the process IDs or host session handles and wait for both.

A and C receive the complete context and assigned diff through stdin. A uses the configured
Codex model at medium effort; C pins GPT-6.2 Sol at medium effort. B uses Claude Opus with high
effort. B's wrapper embeds and extracts the structured result itself. Use `scripts/prepare-reviewer-b-input.sh`
with the same arguments to debug the generated input, and inspect bounded ranges. Do not read back or
recreate the generated input to launch reviewers.

Validate each B result with
`bash "$HOME/.claude/skills/my-pr/scripts/validate-reviewer-b-output.sh" "/absolute/path/to/reviewer-b-review.md"`.
If B completed, received complete input and failed only Markdown validation, skip all B chunks,
record the exact validation failure, and integrate A/C. All other failed or missing runs (including
time limits, auth/quota, permissions, inaccessible input and invalid receipts) make the review
incomplete. Do not use partial logs as findings. For an in-scope single A/C retry,
`run-codex-review.sh` takes role, chunk ID, count, prompt, context and diff in that order.
