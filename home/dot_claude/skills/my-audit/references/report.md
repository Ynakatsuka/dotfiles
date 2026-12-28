# Deliver an audit report

Use the report fields from the selected audit mode or the main skill. If an HTML artifact tool is
available, copy the markup and styles from [the template](../assets/report.html). Escape all quoted
text, use plain code text for file locations, and use HTTPS for external links. Inline the CSS and
keep scripts and network resources out. Keep the page fluid and full width without a body or main
width cap. Summarize decisions waiting for review in the report and put interactive questions in
Inbox options or the question tool.

Save under the project at .ccv/artifacts/audit-<repo>-<YYYYMMDD>.html unless a mode gives another
name. Run git check-ignore -q on the path. If needed, add .ccv/ to the local exclude file reported by
git rev-parse --git-path info/exclude. Keep the report out of the index.

If agent-browser or Playwright is available, render at 1440 and 390 CSS pixels. Confirm the report
fills the wide pane, document.documentElement.scrollWidth is at most 390 at the narrow viewport,
and any wide table scrolls inside its frame. Fix overflow before registering. Register with kind
work and a descriptive name such as <repo> 監査 YYYY-MM-DD. Reply with about three lines for the
counts, attention items, and registered link. If registration is unavailable, give the same report
in chat and leave the repository free of a report file.
