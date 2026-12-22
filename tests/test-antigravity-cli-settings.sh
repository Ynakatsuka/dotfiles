#!/usr/bin/env bash
# Regression tests for Antigravity CLI settings modify script.
# agy rewrites ~/.gemini/antigravity-cli/settings.json with mode 0600 and Go's
# HTML-escaped JSON (\u0026). The modify script must preserve 0600 permissions
# and avoid reformatting when all dotfiles-owned fields are already in place.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

SCRIPT="$REPO_ROOT/home/dot_gemini/antigravity-cli/modify_private_settings.json"
CHEZMOI_BIN="$(command -v chezmoi)" || {
  echo "test-antigravity-cli-settings: chezmoi is required" >&2
  exit 1
}
# Step 6 applies with --parent-dirs, which older chezmoi releases lack.
[[ "$("$CHEZMOI_BIN" apply --help 2>&1)" == *--parent-dirs* ]] || {
  echo "test-antigravity-cli-settings: chezmoi at $CHEZMOI_BIN lacks 'apply --parent-dirs'; upgrade chezmoi ($("$CHEZMOI_BIN" --version))" >&2
  exit 1
}
CHEZMOI_CONFIG="$TMP_DIR/chezmoi.toml"
: >"$CHEZMOI_CONFIG"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

file_mode() {
  case "$OSTYPE" in
    darwin*) stat -f '%Lp' "$1" ;;
    *) stat -c '%a' "$1" ;;
  esac
}

# 1. Existing file with all owned fields set is returned byte-for-byte unchanged,
# including Go's \u0026 escaping and trailing newline.
escaped_in="$TMP_DIR/escaped.json"
printf '{\n  "colorScheme": "dark",\n  "permissions": {\n    "allow": [\n      "command(*)"\n    ]\n  },\n  "title": {\n    "command": "a \\u0026\\u0026 b"\n  }\n}\n' >"$escaped_in"
escaped_out="$TMP_DIR/escaped-out.json"
bash "$SCRIPT" <"$escaped_in" >"$escaped_out"
cmp -s "$escaped_in" "$escaped_out" || fail "already-satisfied file was reformatted"

# 2. Missing owned fields are merged while preserving unmanaged keys.
partial_out="$(
  bash "$SCRIPT" <<'JSON'
{
  "colorScheme": "light",
  "permissions": {
    "allow": ["read"]
  },
  "trustedWorkspaces": ["/tmp/repo"]
}
JSON
)"
jq -e '
  .colorScheme == "dark"
  and (.permissions.allow == ["command(*)", "read"])
  and (.trustedWorkspaces == ["/tmp/repo"])
' <<<"$partial_out" >/dev/null || fail "partial file was not merged cleanly"

# 3. Empty input renders the managed defaults.
empty_out="$(bash "$SCRIPT" </dev/null)"
jq -e '.colorScheme == "dark" and (.permissions.allow == ["command(*)"])' \
  <<<"$empty_out" >/dev/null || fail "empty input did not render managed defaults"

# 4. Invalid JSON fails loudly rather than silently overwriting the file.
if bash "$SCRIPT" <<<"{" >/dev/null 2>&1; then
  fail "invalid JSON should fail"
fi

# 5. Without jq the script fails, so chezmoi never treats the file as managed
# while silently leaving it alone.
mkdir -p "$TMP_DIR/no-jq-bin"
for tool in bash cat; do
  ln -s "$(command -v "$tool")" "$TMP_DIR/no-jq-bin/$tool"
done
if PATH="$TMP_DIR/no-jq-bin" bash "$SCRIPT" <"$escaped_in" >/dev/null 2>"$TMP_DIR/no-jq.err"; then
  fail "missing jq should fail"
fi
grep -q 'jq is required' "$TMP_DIR/no-jq.err" || fail "missing jq error does not name jq"

# 6. chezmoi deploys the target to ~/.gemini/antigravity-cli/settings.json with
# mode 0600 and reports no diff after agy rewrites it with \u0026 escapes.
DEST_DIR="$TMP_DIR/home"
mkdir -p "$DEST_DIR"
TARGET="$DEST_DIR/.gemini/antigravity-cli/settings.json"
resolved="$("$CHEZMOI_BIN" --config "$CHEZMOI_CONFIG" --source "$REPO_ROOT" --destination "$DEST_DIR" target-path "$SCRIPT")"
[[ "$resolved" == "$TARGET" ]] || fail "unexpected target path: $resolved"

"$CHEZMOI_BIN" --config "$CHEZMOI_CONFIG" --source "$REPO_ROOT" --destination "$DEST_DIR" \
  apply --parent-dirs -- "$TARGET"
[[ "$(file_mode "$TARGET")" == "600" ]] || fail "expected mode 600, got $(file_mode "$TARGET")"

cp "$escaped_in" "$TARGET"
chmod 600 "$TARGET"
diff_out="$("$CHEZMOI_BIN" --config "$CHEZMOI_CONFIG" --source "$REPO_ROOT" --destination "$DEST_DIR" diff -- "$TARGET")"
[[ -z "$diff_out" ]] || fail "unexpected chezmoi diff after agy-style rewrite: $diff_out"

echo "test-antigravity-cli-settings: ok"
