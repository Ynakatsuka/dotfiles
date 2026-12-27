---
name: my-agent
description: >-
  Runs a task on, or asks a second opinion from, another CLI agent (Codex, Gemini, or Claude). Use
  when the request says to have one of them do or judge something, such as 「Codex に聞いて」「Gemini
  で実行」「fable に相談」. Not for work on their settings, models, or updates, nor for two models arguing
  with each other (my-better).
---

# CLI Agent Runner

Delegate a task to an external CLI agent:

- **codex** — OpenAI Codex CLI (`codex exec`)
- **gemini** — Google Antigravity CLI (`agy -p`)
- **claude** — Claude Code CLI (`claude -p`)

## Provider Selection

1. "fable" / "Fable" / asks to consult Claude Fable → `claude --model fable -p`. Pass the alias `fable` verbatim; do not expand it to a dated model ID.
2. "gemini" / "ジェミニ" → `gemini`
3. "claude" / "クロード" → `claude`
4. "codex" / "コーデックス", or no provider named → `codex`. Do not ask which provider to use.

Treat the first argument as a provider only when it is exactly `codex`, `gemini`, `claude`, or `fable`; otherwise the whole argument string is the task prompt. Strip consultation phrasing such as "fableに相談して X" down to `X`. Turn the request into a self-contained prompt with the relevant file paths and context; pass a literal prompt through unchanged.

## Common Notes

- Run delegates with a 10-minute shell timeout.
- Do not hardcode default models; omit `--model` so each CLI's own default stays current. Add it only when the user names a model.
- If the delegate fails, report the error and suggest the user run it interactively (`codex` / `agy` / `claude`).

## Codex

```bash
codex exec "<PROMPT>" </dev/null
```

`codex exec` reads stdin whenever stdin is not a terminal, so always redirect it. For Chrome operation, Computer Use, or Slack access, use `codex-task` as the agent instructions require instead. For long prompts, image input, resume, and model override, read `references/codex.md`.

## Gemini

Before the first `agy -p` of the session, read `references/gemini.md` for preflight, sandbox, and plan-mode rules.

```bash
agy --sandbox --disable-slash-commands -p "<PROMPT>"
```

## Claude

Before the first `claude -p` of the session, read `references/claude.md` for permission-mode rules.

```bash
claude -p "<PROMPT>"
```
