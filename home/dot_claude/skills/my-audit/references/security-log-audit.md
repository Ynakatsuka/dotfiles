# Security log audit

Read-only review of security logs for the servers and public domains the user names.

## Constraints

- Read only. Change no settings, files, firewall rules, or CDN and access-proxy configuration. Make no code change or PR.
- Use the period the user gives; past requests used the last 7 days.
- Over SSH, write `pgrep -f` and `ps | grep` patterns with one bracketed character so they do not match your own shell.
- Put `statement_timeout` on every database query.
- Never include secret values (tokens, passwords) in the report.

## What to check

Production server:

- sshd and auth logs: source IPs with many failures; whether successful logins come from the expected IPs and users.
- Web server access and error logs (for example nginx): path probing, requests for `.env` or `wp-admin`, SQL injection, remote code execution, and path traversal attempts, and any of these that got a 2xx response.
- Container logs: anomalies.
- Database: connection sources and authentication failures.
- Persistence: suspicious processes, cron entries, systemd units, new users, and changes to `authorized_keys`.
- Listening ports (`ss -tlnp`) and sudden disk or CPU use.

CDN, tunnel, or access proxy in front of the domain: with the credentials already available locally, read access-authentication logs, WAF and security events, and tunnel connection records. If they cannot be read, state why and where in the provider's dashboard the user can look.

## Output

One HTML report grouped by severity (緊急 / 要対応 / 問題なし). For each finding give the conclusion, the evidence (counts, timestamps, source IPs, log excerpts), and the recommended action. When the client offers an artifact tool, write it under `.ccv/artifacts/` and register it. Follow the HTML rules in SKILL.md step 4: fluid full width without `max-width` on `body` or `main`, no sideways scrolling at 390 px, and no options or questions in the HTML.

If you find signs of a successful intrusion, keep investigating, preserve the evidence, and put it first in the reply. The final reply gives the conclusion in at most three lines and the report link.
