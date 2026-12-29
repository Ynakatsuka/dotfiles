# Chrome playbook

Use the Chrome plugin through `node_repl` to control the user's own Chrome, following the plugin's skill and docs. Do not switch to Computer Use, the in-app browser, or another browser.

- Open a new tab for the task and leave the user's existing tabs alone unless the task names one.
- The user's Chrome sessions are usually signed in. If a site required by the task or approved by the user asks for a login, sign in with 1Password credentials following `my-browser` (over HTTPS, match exact hostname first, else a unique same registrable domain per Public Suffix List excluding shared suffixes like `github.io`; verify the login page origin before filling; read credentials and any item-stored OTP by `<vault-id>/<item-id>` inside a single `node_repl` call via `execFile`/`execFileSync("op", ...)`, passing values straight to the Chrome plugin input call without returning, logging, or including them in errors). Stop and report the site and the step if `node_repl` cannot run `op` safely, the login is outside the task without approval, the page is non-HTTPS or redirects to a different domain/IdP, `op` is signed out or no unique match exists, credentials are rejected, or the site asks for an SMS/email/authenticator-app code, passkey, or CAPTCHA.
- Attach files through the file chooser flow in the plugin's file upload doc, with absolute paths.
- Finalizing a purchase, transfer, contract, message send, post, form submission (other than a login permitted above), deletion, or similar action needs a confirmation right before the action even when the task approves signing in or the overall task. Prepare everything, stop just before that action, and report it as a confirmation request.
- Close the tabs you opened when the task is done, unless the task asks to keep them.
