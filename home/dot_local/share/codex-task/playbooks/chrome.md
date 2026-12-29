# Chrome playbook

Use the Chrome plugin through `node_repl` to control the user's own Chrome, following the plugin's skill and docs. Do not switch to Computer Use, the in-app browser, or another browser.

- Open a new tab for the task and leave the user's existing tabs alone unless the task names one.
- The user's Chrome sessions are usually signed in. If a site required by the task or approved by the user asks for a login, sign in with 1Password credentials following `my-browser` (match HTTPS and exact hostname, verify the login page origin before filling, and read fields by `<vault-id>/<item-id>` inside a single `node_repl` call via `execFile`/`execFileSync("op", ["read", ...])`, passing values straight to the Chrome plugin input call without returning, logging, or including them in errors). If `node_repl` cannot run `op` safely without exposing secrets, the login is outside the requested task without approval, `op` is signed out or no unique site-matching item exists, credentials are rejected, or the site asks for a passkey, SMS/one-time code, or CAPTCHA, stop and report the site and the step.
- Attach files through the file chooser flow in the plugin's file upload doc, with absolute paths.
- Finalizing a purchase, transfer, contract, message send, post, form submission (other than a login permitted above), deletion, or similar action needs a confirmation right before the action even when the task approves signing in or the overall task. Prepare everything, stop just before that action, and report it as a confirmation request.
- Close the tabs you opened when the task is done, unless the task asks to keep them.
