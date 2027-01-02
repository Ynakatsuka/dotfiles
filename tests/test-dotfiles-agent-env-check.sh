#!/usr/bin/env bash
# Contract tests for dotfiles-agent-env-check duplicate config detection on
# isolated temporary Linux and macOS HOME fixtures.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO_ROOT/home/dot_local/bin/executable_dotfiles-agent-env-check"
CLAUDE_SETTINGS="$REPO_ROOT/home/.chezmoitemplates/claude-settings.json"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/test-agent-env-check.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

JQ_BIN="$(command -v jq)" || {
  echo "test-dotfiles-agent-env-check: jq is required" >&2
  exit 1
}
PYTHON3_BIN="$(command -v python3)" || {
  echo "test-dotfiles-agent-env-check: python3 is required" >&2
  exit 1
}
"$PYTHON3_BIN" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' || {
  echo "test-dotfiles-agent-env-check: Python 3.11+ is required (found $("$PYTHON3_BIN" --version 2>&1))" >&2
  exit 1
}
UNAME_BIN="$(command -v uname)" || {
  echo "test-dotfiles-agent-env-check: uname is required" >&2
  exit 1
}

BIN_DIR="$TMP_DIR/bin"
FIXTURE_HOME="$TMP_DIR/home"
OS_FILE="$TMP_DIR/os-name"
mkdir -p "$BIN_DIR" "$FIXTURE_HOME"

for stub in codex gh uv ruff gcloud yq fd rg ast-grep rtk; do
  cat >"$BIN_DIR/$stub" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$BIN_DIR/$stub"
done
ln -s "$JQ_BIN" "$BIN_DIR/jq"
ln -s "$PYTHON3_BIN" "$BIN_DIR/python3"
cat >"$BIN_DIR/uname" <<EOF
#!/usr/bin/env bash
set -euo pipefail
if [ "\${1:-}" = "-s" ] && [ -s $(printf '%q' "$OS_FILE") ]; then
  cat $(printf '%q' "$OS_FILE")
  exit 0
fi
exec $(printf '%q' "$UNAME_BIN") "\$@"
EOF
chmod +x "$BIN_DIR/uname"

cat >"$FIXTURE_HOME/.zshenv" <<EOF
export PATH=$(printf '%q' "$BIN_DIR"):"\$PATH"
EOF

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

reset_fixture() {
  local os_name=$1
  printf '%s\n' "$os_name" >"$OS_FILE"
  rm -rf "$FIXTURE_HOME/.claude.json" "$FIXTURE_HOME/.codex"
}

run_check() {
  HOME="$FIXTURE_HOME" bash "$SCRIPT" 2>&1
}

# 1. Clean Linux home (no config files) passes.
reset_fixture Linux
out="$(run_check)" || fail "clean Linux home failed: $out"
grep -q '^dotfiles-agent-env-check: OK$' <<<"$out" || fail "missing OK line: $out"

# 2. Clean Linux home with unrelated MCP entries passes.
reset_fixture Linux
cat >"$FIXTURE_HOME/.claude.json" <<'EOF'
{"mcpServers":{"other":{"type":"http","url":"https://example.invalid"}}}
EOF
mkdir -p "$FIXTURE_HOME/.codex"
cat >"$FIXTURE_HOME/.codex/config.toml" <<'EOF'
model = "gpt-6.2-sol"
EOF
out="$(run_check)" || fail "clean Linux configs failed: $out"
grep -q '^dotfiles-agent-env-check: OK$' <<<"$out" || fail "missing OK line: $out"

# 3. Clean macOS home with one valid [mcp_servers.node_repl] + .env and an unrelated
#    server with a similar key name passes without false positives.
reset_fixture Darwin
cat >"$FIXTURE_HOME/.claude.json" <<'EOF'
{"mcpServers":{}}
EOF
mkdir -p "$FIXTURE_HOME/.codex"
cat >"$FIXTURE_HOME/.codex/config.toml" <<'EOF'
model = "gpt-6.2-sol"

[mcp_servers.node_repl]
command = "/Applications/ChatGPT.app/Contents/Resources/node_repl"
args = []

[mcp_servers.node_repl.env]
NODE_REPL_TRUSTED_SERVICES = '{"browser":"/fixture/browser.mjs"}'

[mcp_servers.node-repl]
command = "/usr/local/bin/unrelated-tool"
EOF
out="$(run_check)" || fail "clean macOS single node_repl failed: $out"
grep -q '^dotfiles-agent-env-check: OK$' <<<"$out" || fail "missing OK line: $out"

# 4. Linux ~/.claude.json user-scope mcpServers.slack fails with removal command.
reset_fixture Linux
cat >"$FIXTURE_HOME/.claude.json" <<'EOF'
{"mcpServers":{"slack":{"type":"http","url":"https://mcp.slack.com/mcp"}}}
EOF
set +e
out="$(run_check)"
rc=$?
set -e
[ "$rc" -ne 0 ] || fail "Linux duplicate slack MCP passed unexpectedly"
grep -q 'Duplicate user-scope Slack MCP server' <<<"$out" || fail "missing slack diagnostic: $out"
grep -q 'claude mcp remove -s user slack' <<<"$out" || fail "missing slack removal command: $out"
grep -q "jq '.mcpServers // {} | keys' ~/.claude.json" <<<"$out" || fail "missing slack verify command: $out"

# 5. macOS case-variant Slack key in ~/.claude.json fails with exact key name.
reset_fixture Darwin
cat >"$FIXTURE_HOME/.claude.json" <<'EOF'
{"mcpServers":{"Slack":{"type":"http","url":"https://mcp.slack.com/mcp"}}}
EOF
set +e
out="$(run_check)"
rc=$?
set -e
[ "$rc" -ne 0 ] || fail "macOS duplicate Slack MCP passed unexpectedly"
grep -q 'claude mcp remove -s user Slack' <<<"$out" || fail "missing case-preserving removal command: $out"

# 6. Malformed, empty, whitespace-only, and multi-object ~/.claude.json fail cleanly.
for bad_json_case in "syntax" "empty" "whitespace" "multi"; do
  reset_fixture Linux
  case "$bad_json_case" in
    syntax) printf '{bad json\n' >"$FIXTURE_HOME/.claude.json" ;;
    empty) : >"$FIXTURE_HOME/.claude.json" ;;
    whitespace) printf '   \n\t\n' >"$FIXTURE_HOME/.claude.json" ;;
    multi) printf '{}{}\n' >"$FIXTURE_HOME/.claude.json" ;;
  esac
  set +e
  out="$(run_check)"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "malformed ~/.claude.json ($bad_json_case) passed unexpectedly"
  grep -q 'Invalid JSON in' <<<"$out" || fail "missing invalid JSON diagnostic ($bad_json_case): $out"
done

# 7. macOS duplicate [mcp_servers.node_repl] table headers fail with remediation commands.
reset_fixture Darwin
mkdir -p "$FIXTURE_HOME/.codex"
cat >"$FIXTURE_HOME/.codex/config.toml" <<'EOF'
[mcp_servers.node_repl]
command = "/fixture/a/node_repl"

[mcp_servers.node_repl]
command = "/fixture/b/node_repl"
EOF
set +e
out="$(run_check)"
rc=$?
set -e
[ "$rc" -ne 0 ] || fail "duplicate [mcp_servers.node_repl] headers passed unexpectedly"
grep -q 'Invalid TOML in' <<<"$out" || fail "missing TOML decode error detail: $out"
grep -q 'Duplicate node_repl MCP table' <<<"$out" || fail "missing duplicate header diagnostic: $out"
grep -q 'lines 1,4' <<<"$out" || fail "missing duplicate header line numbers: $out"
grep -q 'cp -n ~/.codex/config.toml' <<<"$out" || fail "missing backup command: $out"
grep -q 'tomllib.loads' <<<"$out" || fail "missing TOML verify command: $out"

# 8. macOS duplicate [mcp_servers.node_repl.env] subtable headers fail.
reset_fixture Darwin
mkdir -p "$FIXTURE_HOME/.codex"
cat >"$FIXTURE_HOME/.codex/config.toml" <<'EOF'
[mcp_servers.node_repl]
command = "/fixture/node_repl"

[mcp_servers.node_repl.env]
A = "1"

[mcp_servers.node_repl.env]
B = "2"
EOF
set +e
out="$(run_check)"
rc=$?
set -e
[ "$rc" -ne 0 ] || fail "duplicate [mcp_servers.node_repl.env] passed unexpectedly"
grep -q 'Duplicate node_repl MCP table' <<<"$out" || fail "missing duplicate .env header diagnostic: $out"

# 9. Unrelated TOML syntax error with a valid single node_repl (and fake header in multiline string)
#    reports the real TOML error without printing node_repl removal instructions.
reset_fixture Darwin
mkdir -p "$FIXTURE_HOME/.codex"
cat >"$FIXTURE_HOME/.codex/config.toml" <<'EOF'
note = """
[mcp_servers.node_repl]
"""

[mcp_servers.node_repl]
command = "/fixture/node_repl"

[other]
broken = [
EOF
set +e
out="$(run_check)"
rc=$?
set -e
[ "$rc" -ne 0 ] || fail "unrelated TOML error passed unexpectedly"
grep -q 'Invalid TOML in' <<<"$out" || fail "missing real TOML error: $out"
! grep -q 'Duplicate node_repl' <<<"$out" || fail "unrelated TOML error misreported as duplicate node_repl: $out"
! grep -q 'remove duplicates' <<<"$out" || fail "unrelated TOML error printed node_repl removal instructions: $out"

# 10. macOS valid TOML with two confirmed node_repl registrations (same binary / trusted env) fails.
reset_fixture Darwin
mkdir -p "$FIXTURE_HOME/.codex"
cat >"$FIXTURE_HOME/.codex/config.toml" <<'EOF'
[mcp_servers.node_repl]
command = "/fixture/node_repl"

[mcp_servers.legacy_repl]
command = "/opt/chatgpt/node_repl"
EOF
set +e
out="$(run_check)"
rc=$?
set -e
[ "$rc" -ne 0 ] || fail "duplicate node_repl by command basename passed unexpectedly"
grep -q 'Duplicate node_repl MCP server entries' <<<"$out" || fail "missing command-based duplicate diagnostic: $out"
grep -q 'legacy_repl, node_repl' <<<"$out" || fail "missing conflicting key names: $out"

# 11. Control characters in quoted TOML keys are escaped rather than emitted raw.
reset_fixture Darwin
mkdir -p "$FIXTURE_HOME/.codex"
cat >"$FIXTURE_HOME/.codex/config.toml" <<'EOF'
[mcp_servers.node_repl]
command = "/fixture/node_repl"

[mcp_servers."bad\n\u001b[31mkey"]
command = "/opt/chatgpt/node_repl"
EOF
set +e
out="$(run_check)"
rc=$?
set -e
[ "$rc" -ne 0 ] || fail "duplicate node_repl with control-char key passed unexpectedly"
grep -q 'Duplicate node_repl MCP server entries' <<<"$out" || fail "missing control-char duplicate diagnostic: $out"
grep -qF "'bad\\n\\x1b[31mkey'" <<<"$out" || fail "control-char key was not escaped safely: $out"
! LC_ALL=C grep -q $'\033' <<<"$out" || fail "raw ESC control character leaked into stderr"

# 12. Linux duplicate [mcp_servers.node_repl] also fails.
reset_fixture Linux
mkdir -p "$FIXTURE_HOME/.codex"
cat >"$FIXTURE_HOME/.codex/config.toml" <<'EOF'
[mcp_servers.node_repl]
command = "/fixture/a/node_repl"

[mcp_servers.node_repl]
command = "/fixture/b/node_repl"
EOF
set +e
out="$(run_check)"
rc=$?
set -e
[ "$rc" -ne 0 ] || fail "Linux duplicate [mcp_servers.node_repl] passed unexpectedly"
grep -q 'Duplicate node_repl MCP table' <<<"$out" || fail "missing Linux duplicate header diagnostic: $out"

# 13. Simultaneous ~/.claude.json slack + duplicate node_repl reports both in one run.
reset_fixture Darwin
cat >"$FIXTURE_HOME/.claude.json" <<'EOF'
{"mcpServers":{"slack":{"type":"http"}}}
EOF
mkdir -p "$FIXTURE_HOME/.codex"
cat >"$FIXTURE_HOME/.codex/config.toml" <<'EOF'
[mcp_servers.node_repl]
command = "/fixture/a/node_repl"

[mcp_servers.node_repl]
command = "/fixture/b/node_repl"
EOF
set +e
out="$(run_check)"
rc=$?
set -e
[ "$rc" -ne 0 ] || fail "combined duplicates passed unexpectedly"
grep -q 'claude mcp remove -s user slack' <<<"$out" || fail "combined run omitted slack error: $out"
grep -q 'Duplicate node_repl MCP table' <<<"$out" || fail "combined run omitted node_repl error: $out"

# 14. Claude settings template deterministically denies Slack MCP tools.
"$JQ_BIN" -e '
  (.permissions.deny | index("mcp__slack__*")) != null
  and (.permissions.deny | index("mcp__claude_ai_Slack__*")) != null
' "$CLAUDE_SETTINGS" >/dev/null ||
  fail "claude-settings.json does not deny Claude Slack MCP tools"

echo "test-dotfiles-agent-env-check: OK"
