# Claude Code CLI

Run `command -v claude` first. Use print mode from the authorized working directory.

```bash
claude -p --permission-mode plan "<PROMPT>"
claude -p --permission-mode acceptEdits "<PROMPT>"
claude -p --permission-mode plan --model fable "<PROMPT>"
```

Use `plan` for read-only review and `acceptEdits` when the request authorizes workspace edits.
State the required boundary in the prompt and check which tools the session can access.
For other tasks, omit the mode only when the configured default meets the task's permissions.
Use `--output-format json` when the caller must parse the response.

Keep `auto` out of the default workflow. A deployment can disable it and headless commands may
still be denied. Check the exit status and permission denials. Retry only with a mode consistent
with the user's authorization. Bypass modes require the user's explicit approval. If the CLI is
missing or requires sign-in, tell the user the installation or authentication step.
