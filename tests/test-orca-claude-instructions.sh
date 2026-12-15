#!/usr/bin/env bash
# Regression tests for orca-claude-instructions: it adds the global CLAUDE.md
# import and the rules link only where an Orca Claude account lacks them, and
# leaves every existing entry unchanged.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'chmod -R u+w "$TMP_DIR"; rm -rf "$TMP_DIR"' EXIT

SCRIPT="$REPO_ROOT/home/dot_local/bin/executable_orca-claude-instructions"
TEMPLATE="$REPO_ROOT/home/run_after_orca-claude-instructions.sh.tmpl"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

run() {
  bash "$SCRIPT"
}

export HOME="$TMP_DIR/home"
export ORCA_USER_DATA_PATH="$TMP_DIR/orca"
PROFILES="$ORCA_USER_DATA_PATH/claude-profiles"
mkdir -p "$HOME/.claude/rules"
printf 'global\n' >"$HOME/.claude/CLAUDE.md"
printf 'rule\n' >"$HOME/.claude/rules/style.md"

# Without Orca there is nothing to do.
out=$(run) || fail "run without Orca failed"
[[ -z "$out" ]] || fail "run without Orca printed: $out"
[[ ! -e "$ORCA_USER_DATA_PATH" ]] || fail "run without Orca created $ORCA_USER_DATA_PATH"

# fresh: empty account home. own: account-owned files. dangling: broken links.
# pending: account folder before Orca creates its home. linked: home is a link.
mkdir -p "$PROFILES/fresh/home" "$PROFILES/own/home/rules" "$PROFILES/dangling/home" \
  "$PROFILES/pending" "$PROFILES/linked" "$TMP_DIR/elsewhere"
printf '/Users/me/custom\n' >"$PROFILES/selected-host"
printf 'own\n' >"$PROFILES/own/home/CLAUDE.md"
printf 'own rule\n' >"$PROFILES/own/home/rules/own.md"
ln -s "$TMP_DIR/missing.md" "$PROFILES/dangling/home/CLAUDE.md"
ln -s "$TMP_DIR/missing" "$PROFILES/dangling/home/rules"
ln -s "$TMP_DIR/elsewhere" "$PROFILES/linked/home"

out=$(run) || fail "first run failed"
[[ $(<"$PROFILES/fresh/home/CLAUDE.md") == '@~/.claude/CLAUDE.md' ]] ||
  fail "fresh CLAUDE.md does not import ~/.claude/CLAUDE.md"
[[ $(readlink "$PROFILES/fresh/home/rules") == "$HOME/.claude/rules" ]] ||
  fail "fresh rules is not linked to ~/.claude/rules"
[[ $(<"$PROFILES/own/home/CLAUDE.md") == own && ! -L "$PROFILES/own/home/rules" ]] ||
  fail "own account entries changed"
[[ $(ls "$PROFILES/own/home/rules") == own.md ]] || fail "own rules directory changed"
[[ $(readlink "$PROFILES/dangling/home/CLAUDE.md") == "$TMP_DIR/missing.md" &&
$(readlink "$PROFILES/dangling/home/rules") == "$TMP_DIR/missing" ]] ||
  fail "broken links changed"
[[ ! -e "$TMP_DIR/missing.md" && ! -e "$TMP_DIR/missing" ]] || fail "wrote through a broken link"
[[ ! -e "$PROFILES/pending/home" ]] || fail "created a home for a pending account"
[[ -z $(ls -A "$TMP_DIR/elsewhere") ]] || fail "wrote through a linked account home"
[[ $(grep -c . <<<"$out") == 2 ]] || fail "expected two change lines, got: $out"

# A repeated apply changes nothing.
out=$(run) || fail "second run failed"
[[ -z "$out" ]] || fail "second run printed: $out"

# Empty or missing global rules and a missing global CLAUDE.md add nothing.
mkdir -p "$PROFILES/later/home"
rm "$HOME/.claude/rules/style.md" "$HOME/.claude/CLAUDE.md"
run >/dev/null || fail "run with empty rules failed"
rmdir "$HOME/.claude/rules"
run >/dev/null || fail "run without rules failed"
[[ -z $(ls -A "$PROFILES/later/home") ]] || fail "added entries without global instructions"

# A failed write stops the apply with the path that failed.
if [[ $(id -u) != 0 ]]; then
  printf 'global\n' >"$HOME/.claude/CLAUDE.md"
  chmod a-w "$PROFILES/later/home"
  status=0
  err=$(run 2>&1 >/dev/null) || status=$?
  [[ $status == 1 && $err == *"failed to create $PROFILES/later/home/CLAUDE.md"* ]] ||
    fail "unwritable home: status $status, stderr: $err"
  chmod u+w "$PROFILES/later/home"
fi

# The chezmoi hook runs the script only on macOS.
if command -v chezmoi >/dev/null 2>&1; then
  rendered=$(chezmoi -S "$REPO_ROOT/home" execute-template <"$TEMPLATE")
  if [[ $(uname -s) == Darwin ]]; then
    [[ $rendered == *'exec "$HOME/.local/bin/orca-claude-instructions"'* ]] ||
      fail "macOS hook does not run the script"
  else
    [[ -z "$rendered" ]] || fail "hook renders outside macOS: $rendered"
  fi
fi

echo "test-orca-claude-instructions: OK"
