# Security log audit

Use the servers, domains, and time window from the request. Read only. Leave files, settings,
firewall, CDN and access-proxy configuration untouched. Create no PR or code changes. Set
statement_timeout on every database query and omit secret values from the report. For pgrep -f
and ps | grep patterns over SSH, bracket one character so the command does not match itself.

| Source | Look for |
| --- | --- |
| SSH and auth | Repeated failures by source, and successful logins from unexpected users or IPs. |
| Web access and errors | Path probes, attempts to access secrets or administrative routes, injection and traversal indicators, and suspicious requests that received 2xx. |
| Containers and database | Anomalies, database connection sources, and authentication failures. |
| Hosts | Unexpected processes, cron entries, systemd units, users or authorized_keys changes, listening ports (ss -tlnp), and resource spikes. |
| CDN, tunnel, or access proxy | Authentication logs, security and WAF events, and tunnel records using existing local access. Name the blocked source and dashboard location when access is missing. |

Group the report by 緊急 / 要対応 / 問題なし. For each finding give the conclusion, counts,
timestamps, source IPs or redacted excerpts, and the recommended action. If successful intrusion is
suspected, continue the read-only investigation, preserve evidence, and lead with it in the reply.
In a registered report, 緊急 is high severity, 要対応 is medium or low, and 問題なし goes in a chapter
table instead of the findings. Follow the audit report delivery and give the conclusion and link in at most three lines.
