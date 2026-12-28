# Codex CLI

For Chrome operation, Computer Use, or Slack access, follow the agent instructions for `codex-task`.
For other tasks, use `codex exec` from the authorized working directory.

```bash
codex exec --sandbox read-only "<PROMPT>" </dev/null
codex exec --sandbox workspace-write "<PROMPT>" </dev/null
```

Use the first command for read-only consultation and the second for authorized workspace edits.
Tell the delegate what it may read or change. A shell sandbox restricts shell file access, so keep
any connected tools with write capabilities outside the scope of a consultation. Check the effective
approval and sandbox settings before relying on configuration defaults. Do not print credentials or
entire configuration files.

`codex exec` appends piped stdin to a prompt. Close it with `</dev/null` unless passing input from
a file or pipe. Use a fresh output path or `>|` when redirecting with zsh's `noclobber` enabled.

```bash
codex exec --sandbox read-only - < prompt.md
git diff main... | codex exec --sandbox read-only "Review this diff."
codex exec --sandbox read-only -i path/to/image.png "<PROMPT>" </dev/null
codex exec --sandbox read-only --model <MODEL> "<PROMPT>" </dev/null
codex exec --sandbox read-only resume "<SESSION_ID>" "<PROMPT>" </dev/null
```

Put `--sandbox` before `resume`. Use `--last` in place of the session ID only when the latest
recorded session is the intended one.
