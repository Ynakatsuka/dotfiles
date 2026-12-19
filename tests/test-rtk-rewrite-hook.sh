#!/usr/bin/env bash

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SETTINGS="$REPO_ROOT/home/.chezmoitemplates/claude-settings.json"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Install under the deployed names, because rtk-rewrite.sh calls its sibling script.
HOOK_DIR="$TMP_DIR/home/.claude/hooks"
HOOK="$HOOK_DIR/rtk-rewrite.sh"
PATH_HOOK="$HOOK_DIR/ensure-mise-path.sh"
mkdir -p "$TMP_DIR/bin" "$HOOK_DIR" "$TMP_DIR/home/.local/bin"
for name in rtk-rewrite ensure-mise-path; do
  install -m 755 "$REPO_ROOT/home/dot_claude/hooks/executable_$name.sh" "$HOOK_DIR/$name.sh"
done
install -m 755 "$REPO_ROOT/home/dot_local/bin/executable_bulk-read-guard" "$TMP_DIR/home/.local/bin/bulk-read-guard"

cat >"$TMP_DIR/bin/rtk" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  --version)
    echo "rtk ${RTK_TEST_VERSION:-0.49.0}"
    ;;
  rewrite)
    printf '%s\n' "$*" >>"$RTK_TEST_CALLS"
    shift
    case "$1" in
      *'rtk '* | *'echo hi') exit 1 ;;
      *'denied-command') exit 2 ;;
    esac
    printf 'rtk %s\n' "$*"
    if [[ "$1" == find\ * || "$1" == *'| find '* ]]; then
      exit 3
    fi
    exit 0
    ;;
  *)
    exit 64
    ;;
esac
EOF
chmod +x "$TMP_DIR/bin/rtk"

export HOME="$TMP_DIR/home"
export PATH="$TMP_DIR/bin:/usr/bin:/bin"
unset MISE_DATA_DIR XDG_DATA_HOME
export RTK_TEST_CALLS="$TMP_DIR/rtk-calls"

run_hook() {
  local command=$1 mode=${2:-default} hook=${3:-$HOOK}
  jq -cn --arg command "$command" --arg mode "$mode" '{
    hook_event_name: "PreToolUse",
    permission_mode: $mode,
    tool_name: "Bash",
    tool_input: {command: $command, description: "test"}
  }' >"$TMP_DIR/input.json"
  bash "$hook" <"$TMP_DIR/input.json"
}

assert_rewritten() {
  local command=$1 expected_decision=$2 output rewritten decision
  : >"$RTK_TEST_CALLS"
  output="$(run_hook "$command")"
  rewritten="$(jq -r '.hookSpecificOutput.updatedInput.command' <<<"$output")"
  [ "$rewritten" = "rtk $command" ] || {
    echo "FAIL: command was not rewritten: $command" >&2
    exit 1
  }
  [ -s "$RTK_TEST_CALLS" ] || {
    echo "FAIL: RTK was not called: $command" >&2
    exit 1
  }
  decision="$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$output")"
  [ "$decision" = "$expected_decision" ] || {
    echo "FAIL: wrong permission decision for $command: $decision" >&2
    exit 1
  }
}

assert_rewritten 'find . -type f -o -type l' ''
assert_rewritten 'find . -not -name "*.py"' ''
assert_rewritten 'find . -type f -exec echo {} \;' ''
assert_rewritten 'find . -type f -execdir echo {} \;' ''
assert_rewritten 'find . \( -name "*.py" \)' ''
assert_rewritten "find . '(' -name '*.py' ')'" ''
assert_rewritten 'find . "(" -name "*.py" ")"' ''
assert_rewritten 'printf x | find . -delete' ''
assert_rewritten 'find . -type f -name "*.py"' ''
assert_rewritten 'git status --short' allow
RTK_TEST_VERSION=1.0.0 assert_rewritten 'git status --short' allow

assert_version_bypassed() {
  local version=$1 warning=$2 output
  : >"$RTK_TEST_CALLS"
  output="$(RTK_TEST_VERSION="$version" run_hook 'find . -type f -o -type l' 2>"$TMP_DIR/version.err")"
  [ -z "$output" ] || {
    echo "FAIL: RTK $version command was rewritten" >&2
    exit 1
  }
  [ ! -s "$RTK_TEST_CALLS" ] || {
    echo "FAIL: RTK $version rewrite was called" >&2
    exit 1
  }
  grep -q "$warning" "$TMP_DIR/version.err" || {
    echo "FAIL: RTK $version warning is missing" >&2
    exit 1
  }
}
assert_version_bypassed 0.43.0 'need >= 0.49.0'
assert_version_bypassed 0.48.9 'need >= 0.49.0'
assert_version_bypassed unknown 'cannot determine rtk version'

export MISE_DATA_DIR="$TMP_DIR/mise"
mkdir -p "$MISE_DATA_DIR/shims"

output="$(run_hook 'git status --short' default "$PATH_HOOK")"
[ "$(jq -r '.hookSpecificOutput.updatedInput.command' <<<"$output")" = \
  "export PATH=\"$MISE_DATA_DIR/shims:\$PATH\"; git status --short" ] || {
  echo "FAIL: mise shims were not prepended" >&2
  exit 1
}

: >"$RTK_TEST_CALLS"
for hook in "$HOOK" "$PATH_HOOK"; do
  output="$(run_hook 'git status --short' plan "$hook")"
  [ -z "$output" ] || {
    echo "FAIL: command was rewritten in plan mode: $hook" >&2
    exit 1
  }
done
[ ! -s "$RTK_TEST_CALLS" ] || {
  echo "FAIL: RTK rewrite was called in plan mode" >&2
  exit 1
}

# Claude Code runs every matching hook on the original input in parallel and keeps
# one updatedInput, so exactly one registered hook may change the command.
registered_hooks=()
while IFS= read -r hook; do
  registered_hooks+=("$hook")
done < <(jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[].command' "$SETTINGS")
[ "${#registered_hooks[@]}" -gt 0 ] || {
  echo "FAIL: no Bash PreToolUse hooks are registered" >&2
  exit 1
}

# Print the command that Claude Code would run after all registered Bash hooks.
run_registered_hooks() {
  local command=$1 hook output updated result=$1 updates=0
  jq -cn --arg command "$command" '{
    hook_event_name: "PreToolUse",
    permission_mode: "default",
    tool_name: "Bash",
    tool_input: {command: $command, description: "test"}
  }' >"$TMP_DIR/input.json"
  for hook in "${registered_hooks[@]}"; do
    output="$(bash -c "$hook" <"$TMP_DIR/input.json")" || {
      echo "FAIL: registered hook failed: $hook" >&2
      return 1
    }
    [ -n "$output" ] || continue
    updated="$(jq -r '.hookSpecificOutput.updatedInput.command // empty' <<<"$output")"
    [ -n "$updated" ] || continue
    result=$updated
    updates=$((updates + 1))
  done
  [ "$updates" -le 1 ] || {
    echo "FAIL: $updates registered hooks changed the same command: $command" >&2
    return 1
  }
  printf '%s\n' "$result"
}

assert_final_command() {
  local command=$1 expected=$2 actual
  actual="$(run_registered_hooks "$command")"
  [ "$actual" = "$expected" ] || {
    printf 'FAIL: wrong command after the registered hooks\n  expected: %s\n  actual:   %s\n' "$expected" "$actual" >&2
    exit 1
  }
}

prefix="export PATH=\"$MISE_DATA_DIR/shims:\$PATH\"; "
assert_final_command 'git status --short' "${prefix}rtk git status --short"
assert_final_command 'find . -type f' "${prefix}rtk find . -type f"
assert_final_command 'echo hi' "${prefix}echo hi"
assert_final_command 'denied-command' "${prefix}denied-command"
RTK_TEST_VERSION=0.48.9 assert_final_command 'git status --short' "${prefix}git status --short" 2>/dev/null

# Running the hooks again on their own output adds no second prefix.
assert_final_command "${prefix}rtk git status --short" "${prefix}rtk git status --short"
assert_final_command "${prefix}echo hi" "${prefix}echo hi"

# The prefix must not change the permission decision that RTK made.
[ "$(run_hook 'git status --short' | jq -r '.hookSpecificOutput.permissionDecision')" = allow ] || {
  echo "FAIL: the mise PATH prefix dropped RTK's allow decision" >&2
  exit 1
}
[ "$(run_hook 'find . -type f' | jq -r '.hookSpecificOutput | has("permissionDecision")')" = false ] || {
  echo "FAIL: the mise PATH prefix added a permission decision to an ask rule" >&2
  exit 1
}

echo "test-rtk-rewrite-hook: OK"
