---
name: my-browser
description: >-
  Chooses and drives a browser: the user's signed-in Chrome, or a headless one. Use before opening
  or operating a website or web app, signing in, filling forms, reading rendered pages, or taking
  screenshots (「ブラウザで」「サイトを開いて」「スクショ」). Not for public research that web search answers, or for
  desktop apps.
compatibility: >-
  Local machine is macOS with Google Chrome; the server is Linux. Needs agent-browser and
  playwright-cli on PATH, and the 1Password CLI `op` for stored credentials.
---

# Choose and operate a browser

Run `uname -s` to distinguish the user's Mac (`Darwin`) from a Linux server. Use web search or a
connector for public read-only questions they can answer.

| Work | Browser |
|---|---|
| Development app, automated check, or isolated screenshot | Fresh headless profile. Use the project's Playwright setup when available. |
| On Mac, ordinary site work or work needing the user's sign-in, passkey, extensions, tabs, password manager, or live view | The user's Chrome through the signed-in browser integration. Use headless on Mac for scripted work, extraction without user state, or login with approved stored credentials. |
| On Linux | Headless. If a sign-in, one-time code, passkey, CAPTCHA, payment or confirmation needs the user, use a session browser tool that hands off that step. Without one, report the site and precise blocker. |

Follow the approved scope through the requested outcome. Ask when an action is outside that scope,
irreversible, or requires the user. On browser failure, report the error and name the browser you
switch to. Before retrying a send, post or submit with an unknown outcome, check whether it already
happened. If the outcome is still unknown, ask before repeating it.

## Client differences

- **Claude Code:** Delegate browser work with `codex-task --prompt-file <file>`. Add `--use chrome`
  for signed-in Chrome. Include exact URLs, input, authorized actions and absolute attachment or
  output paths. Background long runs and check the reported tool calls and result. Relay a user
  decision and continue with the printed `--resume` command. If delegation fails, report it, check
  completed actions, then continue from the first unfinished step. Use Claude in Chrome through
  `chrome-browser` for the signed-in route when needed. Run project tests and local mock rendering
  from `my-visual` directly.
- **Codex:** Use the Chrome plugin for the signed-in route.
- **Gemini:** Run the headless CLI directly. For the signed-in route, use an available signed-in
  integration or `codex-task --use chrome --prompt-file <file>` when available. If neither is
  available, report the blocked step.

## Headless

Read `agent-browser skills get core` once per session. Open the URL, use `snapshot -i` to get
element references, and check the resulting state before capture or extraction. Give parallel
tasks distinct `--session <name>` values and close the same session when finished.

After one failed retry with agent-browser, switch to `playwright-cli` for unsupported interactions.
Read the guide path printed by `playwright-cli --help`, run from a temporary directory
(`.playwright-cli/` holds output), and read only relevant snapshot ranges. Load persistent state
(`--state <file>`, `state-load <file>`) only from a file the task names. Keep it outside repositories
and never print it.

## Stored credentials

Use the supplied 1Password reference only. If `op` is signed out or the item is missing, ask the
user. Never search vaults for a substitute, print or write the secret, or ask for it in chat.
Route passkeys and one-time codes through the user handoff.

```bash
set -o pipefail
op read "op://<vault>/<item>/password" \
  | agent-browser auth save <name> --url <login-url> --username <user> --password-stdin \
  && agent-browser auth login <name>
```

After one-off use, including a failed login after a successful save, run
`agent-browser auth delete <name>` to remove the saved entry from its encrypted vault.
