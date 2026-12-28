# Gemini Reference

Use Google Gemini through Antigravity CLI (`agy`). Read this before the first Gemini delegation in
a session.

## Preflight

1. Confirm `command -v agy` succeeds. If it fails, stop and tell the user to install Antigravity CLI
   with the dotfiles bootstrap.
2. When the user names a model, confirm its ID with `agy models` before invoking it.
3. Authentication is managed by Antigravity. If a headless call reports missing or expired
   authentication, stop and ask the user to run `agy` interactively. Do not inspect or print
   credential files.

## Invocation

Run headlessly with `-p`. Use the sandbox and disable slash-command expansion so prompt text
cannot invoke local commands or skills implicitly.

```bash
agy --sandbox --disable-slash-commands -p "<PROMPT>"
```

For analysis that must not edit files, use plan mode without `--disable-slash-commands`:

```bash
agy --mode plan --sandbox -p "<PROMPT>"
```

Antigravity ignores plan mode when `--disable-slash-commands` is present and prints
`warning: --mode plan has no effect while slash command expansion is disabled.` (checked on
1.5.2). Do not combine the two, and keep untrusted document contents out of the prompt in plan
mode.

For an explicitly requested implementation task, use accept-edits inside the sandbox:

```bash
agy --mode accept-edits --sandbox --disable-slash-commands -p "<PROMPT>"
```

Do not use `--dangerously-skip-permissions`. Check stderr for tool denials even when the CLI exits 0. Verify the requested output. Report any
required operation that remains denied within the authorized sandbox.

## Model selection

- Default: omit `--model`.
- User-specified model: confirm the ID with `agy models`, then pass `--model <MODEL>`.
- Workflow-pinned model: a skill may specify a model when that exact model is part of its tested
  contract. Fail clearly if it is unavailable; do not substitute another model.

## Structured output

Use `--output-format json` or `stream-json` when the caller must validate the response.
`--input-format stream-json` requires `--output-format stream-json`. Parse the final `result`
event and verify its status instead of reconstructing the answer from text deltas, and inspect
tool events when the workflow forbids tool use. Treat invalid or incomplete structured output as
a failed delegation.

See the [Antigravity headless reference](https://antigravity.google/docs/cli/headless/) for the
current permission behavior and output format.
