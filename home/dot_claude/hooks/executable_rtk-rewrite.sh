#!/usr/bin/env bash
# rtk-hook-version: 3
# RTK Claude Code hook — rewrites commands to use rtk for token savings.
# Requires: rtk >= 0.49.0, jq
#
# This is a thin delegating hook: all rewrite logic lives in `rtk rewrite`,
# which is the single source of truth (src/discover/registry.rs).
# To add or change rewrite rules, edit the Rust registry — not this file.
#
# Exit code protocol for `rtk rewrite`:
#   0 + stdout  Rewrite found, no deny/ask rule matched → auto-allow
#   1           No RTK equivalent → pass through unchanged
#   2           Deny rule matched → pass through (Claude Code native deny handles it)
#   3 + stdout  Ask rule matched → rewrite but let Claude Code prompt the user
#
# Claude Code runs matching hooks in parallel and keeps only one updatedInput.
# This is therefore the only registered Bash hook that changes the command; it
# hands every command, rewritten or not, to ensure-mise-path.sh for the PATH prefix.

# Ensure mise shims are on PATH so that tools installed via mise (like rtk) are found.
export PATH="${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}/shims:${PATH}"

ENSURE_MISE_PATH="$(dirname "${BASH_SOURCE[0]}")/ensure-mise-path.sh"
INPUT=$(cat)

# RTK leaves the command as is, so only the mise PATH prefix applies.
pass_through() {
  printf '%s' "$INPUT" | "$ENSURE_MISE_PATH"
  exit
}

if ! command -v jq &>/dev/null; then
  echo "[rtk] WARNING: jq is not installed. Hook cannot rewrite commands. Install jq: https://jqlang.github.io/jq/download/" >&2
  exit 0
fi

if ! command -v rtk &>/dev/null; then
  echo "[rtk] WARNING: rtk is not installed or not in PATH. Hook cannot rewrite commands. Install: https://github.com/rtk-ai/rtk#installation" >&2
  pass_through
fi

# RTK 0.49.0 handles the compound find expressions that older releases rewrite
# incorrectly. Keep native commands on older installations.
RTK_VERSION=$(rtk --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
if [ -z "$RTK_VERSION" ]; then
  echo "[rtk] WARNING: cannot determine rtk version (need >= 0.49.0). Keeping native command" >&2
  pass_through
fi
MAJOR=$(echo "$RTK_VERSION" | cut -d. -f1)
MINOR=$(echo "$RTK_VERSION" | cut -d. -f2)
# Require >= 0.49.0
if [ "$MAJOR" -eq 0 ] && [ "$MINOR" -lt 49 ]; then
  echo "[rtk] WARNING: rtk $RTK_VERSION is too old (need >= 0.49.0). Upgrade with mise" >&2
  pass_through
fi

# Plan mode auto-approves native read-only commands only. A rewritten command
# (`rtk grep ...`) needs approval, which read-only sessions cannot give.
if [ "$(echo "$INPUT" | jq -r '.permission_mode // empty')" = "plan" ]; then
  exit 0
fi

CMD=$(echo "$INPUT" | jq -r '.tool_input.command // empty')

if [ -z "$CMD" ]; then
  exit 0
fi

# Delegate all rewrite + permission logic to the Rust binary.
# Capture stderr separately so unexpected failures can be surfaced below.
RTK_STDERR_FILE=$(mktemp)
REWRITTEN=$(rtk rewrite "$CMD" 2>"$RTK_STDERR_FILE")
EXIT_CODE=$?
RTK_STDERR=$(cat "$RTK_STDERR_FILE" 2>/dev/null)
rm -f "$RTK_STDERR_FILE"

case $EXIT_CODE in
  0)
    # Rewrite found, no permission rules matched — safe to auto-allow.
    # If the output is identical, the command was already using RTK.
    [ "$CMD" = "$REWRITTEN" ] && pass_through
    ;;
  1)
    # No RTK equivalent — nothing to rewrite.
    pass_through
    ;;
  2)
    # Deny rule matched — let Claude Code's native deny rule handle it.
    pass_through
    ;;
  3)
    # Ask rule matched — rewrite the command but do NOT auto-allow so that
    # Claude Code prompts the user for confirmation.
    ;;
  *)
    # Unexpected exit code — rtk crashed or misbehaved. Fail open (pass the
    # command through) but surface the cause so failures are not invisible.
    echo "[rtk] WARNING: rtk rewrite exited with unexpected code ${EXIT_CODE}: ${RTK_STDERR//$'\n'/ }" >&2
    pass_through
    ;;
esac

REWRITTEN_INPUT=$(echo "$INPUT" | jq -c --arg cmd "$REWRITTEN" '.tool_input.command = $cmd')
PREFIXED=$(printf '%s' "$REWRITTEN_INPUT" | "$ENSURE_MISE_PATH")
# No output means the prefix is already there or this host has no shims.
if [ -n "$PREFIXED" ]; then
  UPDATED_INPUT=$(echo "$PREFIXED" | jq -c '.hookSpecificOutput.updatedInput')
else
  UPDATED_INPUT=$(echo "$REWRITTEN_INPUT" | jq -c '.tool_input')
fi

if [ "$EXIT_CODE" -eq 3 ]; then
  # Ask: rewrite the command, omit permissionDecision so Claude Code prompts.
  jq -n \
    --argjson updated "$UPDATED_INPUT" \
    '{
      "hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "updatedInput": $updated
      }
    }'
else
  # Allow: rewrite the command and auto-allow.
  jq -n \
    --argjson updated "$UPDATED_INPUT" \
    '{
      "hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "allow",
        "permissionDecisionReason": "RTK auto-rewrite",
        "updatedInput": $updated
      }
    }'
fi
