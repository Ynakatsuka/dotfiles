---
name: my-agent
description: >-
  Runs a task on, or asks a second opinion from, another CLI agent (Codex, Gemini, or Claude). Use
  when the request says to have one of them do or judge something, such as 「Codex に聞いて」「Gemini
  で実行」「fable に相談」. Not for work on their settings, models, or updates, nor for two models arguing
  with each other (my-better).
---

# Run a task on another CLI agent

Use the same workflow for an assigned task and a request that names this skill. Run the delegate
and verify the requested outcome within the authorized scope.

1. Use the named provider: Codex → `codex`, Gemini → `agy`, Claude → `claude`, Fable →
   `claude --model fable`. Default to Codex when the request names no provider. Treat the first
   argument as a provider only if it is exactly `codex`, `gemini`, `claude`, or `fable`.
   Keep the `fable` alias. Omit `--model` unless the request names a model.
2. Read the provider's reference before launch. Match permissions to the task. A consultation
   asking for advice or review is read-only unless the request also authorizes changes.
   Give the delegate the task, working directory, files it may use, and expected result.
   Remove lead-ins such as 「fableに相談して」 when preparing the task. Pass an explicitly supplied
   literal prompt unchanged. Give access only to the material needed and permitted for this run.
3. Run headlessly with a 10-minute timeout. Keep the same provider if a safe retry can repair
   a local invocation or input error. Ask only when blocked by user authentication,
   missing approval, or a decision that changes the task. Keep permission settings within
   the authorized scope. Report persistent errors and the exact step needed to continue.
4. Return the requested judgment with its evidence, or verify the delegated edits and checks
   before reporting completion. A zero exit code alone does not prove the work was done.
   Avoid nested delegation unless it is requested.

| Provider | Reference |
| --- | --- |
| Codex | [Read-only sandbox, stdin, and other inputs](references/codex.md) |
| Gemini | [Sandbox, plan mode, and headless results](references/gemini.md) |
| Claude | [Print mode and permissions](references/claude.md) |
