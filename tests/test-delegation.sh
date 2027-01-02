#!/usr/bin/env bash
# Contract tests for the bulk-read and codex-task delegation scripts and the
# shared bulk-read-guard PreToolUse hook. Uses a fake `codex` so no model is
# called.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GUARD="$REPO_ROOT/home/dot_local/bin/executable_bulk-read-guard"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

CHEZMOI_BIN="$(bash "$REPO_ROOT/tests/resolve-chezmoi.sh")"
mkdir -p "$TMP_DIR/bin" "$TMP_DIR/work" "$TMP_DIR/deployed/.local/bin" "$TMP_DIR/deployed/.local/libexec/delegation" \
  "$TMP_DIR/deployed/.local/share/codex-task/playbooks" \
  "$TMP_DIR/deployed-linux/.local/bin" "$TMP_DIR/deployed-linux/.local/libexec/delegation" \
  "$TMP_DIR/deployed-linux/.local/share/codex-task/playbooks"
cp "$REPO_ROOT/home/dot_local/bin/executable_bulk-read" "$TMP_DIR/deployed/.local/bin/bulk-read"
cp "$REPO_ROOT/home/dot_local/bin/executable_codex-task" "$TMP_DIR/deployed/.local/bin/codex-task"
cp "$REPO_ROOT/home/dot_local/bin/executable_codex-task" "$TMP_DIR/deployed-linux/.local/bin/codex-task"
for pb_tmpl in "$REPO_ROOT"/home/dot_local/share/codex-task/playbooks/*.md.tmpl; do
  pb_name="$(basename "$pb_tmpl" .tmpl)"
  "$CHEZMOI_BIN" execute-template --override-data '{"chezmoi":{"os":"darwin"}}' <"$pb_tmpl" \
    >"$TMP_DIR/deployed/.local/share/codex-task/playbooks/$pb_name"
done
# Pre-populate stale macOS playbooks in the Linux fixture and verify real `chezmoi apply`
# removes them while deploying Linux slack.md (idempotently).
printf 'stale chrome\n' >"$TMP_DIR/deployed-linux/.local/share/codex-task/playbooks/chrome.md"
printf 'stale computer-use\n' >"$TMP_DIR/deployed-linux/.local/share/codex-task/playbooks/computer-use.md"
: >"$TMP_DIR/chezmoi-linux.toml"
apply_linux_playbooks() {
  HOME="$TMP_DIR/deployed-linux" "$CHEZMOI_BIN" \
    --config "$TMP_DIR/chezmoi-linux.toml" \
    --source "$REPO_ROOT" \
    --destination "$TMP_DIR/deployed-linux" \
    --override-data '{"chezmoi":{"os":"linux"}}' \
    apply --force "$TMP_DIR/deployed-linux/.local/share/codex-task/playbooks"
}
apply_linux_playbooks
cp "$REPO_ROOT/home/dot_local/libexec/delegation/codex-exec.bash" \
  "$TMP_DIR/deployed/.local/libexec/delegation/codex-exec.bash"
cp "$REPO_ROOT/home/dot_local/libexec/delegation/codex-exec.bash" \
  "$TMP_DIR/deployed-linux/.local/libexec/delegation/codex-exec.bash"
BULK_READ="$TMP_DIR/deployed/.local/bin/bulk-read"
CODEX_TASK="$TMP_DIR/deployed/.local/bin/codex-task"
CODEX_TASK_LINUX="$TMP_DIR/deployed-linux/.local/bin/codex-task"
cat >"$TMP_DIR/bin/codex" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >"$CODEX_TEST_ARGS"
cat >"$CODEX_TEST_PROMPT"
out=""
while [ $# -gt 0 ]; do
  if [ "$1" = "--output-last-message" ]; then
    out=$2
    break
  fi
  shift
done
[ -n "$out" ] || exit 64
case " $(cat "$CODEX_TEST_ARGS") " in
  *" --json "*)
    echo '{"type":"thread.started","thread_id":"thread-123"}'
    if grep -q 'FAIL_THE_TASK' "$CODEX_TEST_PROMPT"; then
      echo '{"type":"item.completed","item":{"type":"mcp_tool_call","server":"codex_apps","tool":"slack.slack_send_message","status":"completed"}}'
      echo '{"type":"turn.failed","error":{"message":"Chrome extension is not connected."}}'
      echo "stderr noise that must not hide the event error" >&2
      exit 2
    fi
    echo 'progress line that is not JSON'
    echo '{"type":"item.completed","item":{"type":"mcp_tool_call","server":"codex_apps","tool":"slack.slack_send_message_draft","status":"completed","error":null}}'
    echo '{"type":"item.completed","item":{"type":"mcp_tool_call","server":"node_repl","tool":"js","status":"completed"}}'
    echo '{"type":"item.completed","item":{"type":"mcp_tool_call","server":"node_repl","tool":"js","status":"failed"}}'
    echo '{"type":"item.completed","item":{"type":"agent_message","text":"done"}}'
    if grep -q 'ASK_FOR_CONFIRMATION' "$CODEX_TEST_PROMPT"; then
      printf '\n**CONFIRMATION NEEDED:** send the message in #general.\n' >"$out"
    elif ! grep -q 'SKIP_FINAL_MESSAGE' "$CODEX_TEST_PROMPT"; then
      echo "Drafted the Slack reply." >"$out"
    fi
    exit 0
    ;;
esac
if grep -q 'FAIL_THE_READER' "$CODEX_TEST_PROMPT"; then
  echo "ERROR: You've hit your usage limit." >&2
  exit 3
fi
if grep -q 'FAIL_WITHOUT_ERROR_LINE' "$CODEX_TEST_PROMPT"; then
  echo "diagnostic without an ERROR prefix" >&2
  exit 4
fi
echo "Service.java defines the entry point." >"$out"
echo "progress noise that must not reach stdout"
EOF
chmod +x "$TMP_DIR/bin/codex"

# Keep jq reachable behind the fake codex and resolve chezmoi before changing HOME.
JQ_BIN="$(command -v jq)" || {
  echo "test-delegation: jq is required" >&2
  exit 1
}
UNAME_BIN="$(command -v uname)" || {
  echo "test-delegation: uname is required" >&2
  exit 1
}
cat >"$TMP_DIR/bin/uname" <<EOF
#!/usr/bin/env bash
set -euo pipefail
if [ "\${1:-}" = "-s" ] && [ -n "\${CODEX_TEST_UNAME:-}" ]; then
  printf '%s\n' "\$CODEX_TEST_UNAME"
  exit 0
fi
exec $(printf '%q' "$UNAME_BIN") "\$@"
EOF
chmod +x "$TMP_DIR/bin/uname"
JQ_DIR="$(dirname "$JQ_BIN")"
export PATH="$TMP_DIR/bin:$JQ_DIR:/usr/bin:/bin"
export CODEX_TEST_ARGS="$TMP_DIR/codex-args"
export CODEX_TEST_PROMPT="$TMP_DIR/codex-prompt"
mkdir -p "$TMP_DIR/tmp"
export TMPDIR="$TMP_DIR/tmp"

cd "$TMP_DIR/work"
printf 'alpha\nbeta\ngamma\n' >small.txt
seq 1 400 >big.txt
seq 1 351 >edge.txt
seq 1 400 >'sp ace.txt'
printf 'bin\0ary\n' >blob.bin

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# --- bulk-read ------------------------------------------------------------------

: >"$CODEX_TEST_ARGS"
if bash "$BULK_READ" --question "q" missing.txt 2>/dev/null; then
  fail "bulk-read accepted a missing file"
fi
[ ! -s "$CODEX_TEST_ARGS" ] || fail "bulk-read called codex for a missing file"

if bash "$BULK_READ" small.txt 2>/dev/null; then
  fail "bulk-read accepted a call without --question"
fi

answer="$(bash "$BULK_READ" --question "What does small.txt contain?" small.txt 2>/dev/null)"
[ "$answer" = "Service.java defines the entry point." ] ||
  fail "bulk-read stdout is not the reader's final message: $answer"
grep -q -- '--model gpt-6-luna' "$CODEX_TEST_ARGS" || fail "bulk-read did not select gpt-6-luna"
grep -q -- 'model_reasoning_effort="max"' "$CODEX_TEST_ARGS" || fail "bulk-read did not set max reasoning effort"
grep -q -- '--sandbox read-only' "$CODEX_TEST_ARGS" || fail "bulk-read did not run read-only"
grep -q -- '--disable hooks' "$CODEX_TEST_ARGS" || fail "bulk-read did not disable hooks in the reader"
grep -q -- '--disable multi_agent_v2' "$CODEX_TEST_ARGS" || fail "bulk-read did not disable multi-agent v2 in the reader"
grep -q '<question>' "$CODEX_TEST_PROMPT" || fail "prompt lacks the question block"
grep -q 'What does small.txt contain?' "$CODEX_TEST_PROMPT" || fail "prompt lacks the question text"
grep -q '<file path="small.txt" lines="3">' "$CODEX_TEST_PROMPT" || fail "prompt lacks the file wrapper"
grep -q '^gamma$' "$CODEX_TEST_PROMPT" || fail "prompt lacks the file content"

set +e
failure_output="$(bash "$BULK_READ" --question "FAIL_THE_READER" small.txt 2>&1)"
failure_status=$?
set -e
[ "$failure_status" -eq 3 ] || fail "bulk-read did not propagate the reader's exit code: $failure_status"
grep -q 'codex exec failed with exit code 3' <<<"$failure_output" || fail "bulk-read did not report the failure: $failure_output"
grep -q "ERROR: You've hit your usage limit." <<<"$failure_output" || fail "bulk-read hid the reader's error: $failure_output"

set +e
failure_output="$(bash "$BULK_READ" --question "FAIL_WITHOUT_ERROR_LINE" small.txt 2>&1)"
failure_status=$?
set -e
[ "$failure_status" -eq 4 ] || fail "bulk-read did not propagate the unprefixed failure: $failure_status"
grep -q 'diagnostic without an ERROR prefix' <<<"$failure_output" ||
  fail "bulk-read hid the unprefixed diagnostic: $failure_output"

# --- codex-task -----------------------------------------------------------------

: >"$CODEX_TEST_ARGS"
if bash "$CODEX_TASK" 2>/dev/null; then
  fail "codex-task accepted a call without a task"
fi
if bash "$CODEX_TASK" --prompt "   " 2>/dev/null; then
  fail "codex-task accepted a blank task"
fi
if bash "$CODEX_TASK" --prompt "a" --prompt-file small.txt 2>/dev/null; then
  fail "codex-task accepted both --prompt and --prompt-file"
fi
if bash "$CODEX_TASK" --prompt-file missing.md 2>/dev/null; then
  fail "codex-task accepted a missing prompt file"
fi
# Verify OS-conditional playbook & instruction templates omit macOS-only files on Linux.
[ -s "$TMP_DIR/deployed/.local/share/codex-task/playbooks/chrome.md" ] ||
  fail "chrome.md.tmpl did not render on darwin"
[ -s "$TMP_DIR/deployed/.local/share/codex-task/playbooks/computer-use.md" ] ||
  fail "computer-use.md.tmpl did not render on darwin"
[ ! -e "$TMP_DIR/deployed-linux/.local/share/codex-task/playbooks/chrome.md" ] ||
  fail "chezmoi apply on linux did not remove stale chrome.md"
[ ! -e "$TMP_DIR/deployed-linux/.local/share/codex-task/playbooks/computer-use.md" ] ||
  fail "chezmoi apply on linux did not remove stale computer-use.md"
[ -s "$TMP_DIR/deployed-linux/.local/share/codex-task/playbooks/slack.md" ] ||
  fail "chezmoi apply on linux did not deploy slack.md"
linux_slack_before="$(cat "$TMP_DIR/deployed-linux/.local/share/codex-task/playbooks/slack.md")"
apply_linux_playbooks
[ ! -e "$TMP_DIR/deployed-linux/.local/share/codex-task/playbooks/chrome.md" ] ||
  fail "second chezmoi apply on linux recreated chrome.md"
[ "$(cat "$TMP_DIR/deployed-linux/.local/share/codex-task/playbooks/slack.md")" = "$linux_slack_before" ] ||
  fail "second chezmoi apply on linux changed slack.md"
! grep -q 'open -a Slack' "$TMP_DIR/deployed-linux/.local/share/codex-task/playbooks/slack.md" ||
  fail "linux slack.md still contains macOS open -a Slack instructions"
grep -q 'attaching files to an unsent draft requires macOS' "$TMP_DIR/deployed-linux/.local/share/codex-task/playbooks/slack.md" ||
  fail "linux slack.md omitted Linux attachment guard"
grep -q 'open -a Slack' "$TMP_DIR/deployed/.local/share/codex-task/playbooks/slack.md" ||
  fail "darwin slack.md omitted macOS Slack Desktop flow"

linux_claude_md="$("$CHEZMOI_BIN" --source "$REPO_ROOT" execute-template --override-data '{"chezmoi":{"os":"linux"}}' <"$REPO_ROOT/home/dot_claude/CLAUDE.md.tmpl")"
darwin_claude_md="$("$CHEZMOI_BIN" --source "$REPO_ROOT" execute-template --override-data '{"chezmoi":{"os":"darwin"}}' <"$REPO_ROOT/home/dot_claude/CLAUDE.md.tmpl")"
grep -q 'never call `codex-task --use computer-use` or `--use chrome` on Linux' <<<"$linux_claude_md" ||
  fail "linux CLAUDE.md.tmpl did not branch to Linux guidance"
grep -q 'Delegate Computer Use to Codex with `codex-task --use computer-use' <<<"$darwin_claude_md" ||
  fail "darwin CLAUDE.md.tmpl did not branch to macOS guidance"

linux_codex_md="$("$CHEZMOI_BIN" --source "$REPO_ROOT" execute-template --override-data '{"chezmoi":{"os":"linux"}}' <"$REPO_ROOT/home/dot_codex/AGENTS.md.tmpl")"
darwin_codex_md="$("$CHEZMOI_BIN" --source "$REPO_ROOT" execute-template --override-data '{"chezmoi":{"os":"darwin"}}' <"$REPO_ROOT/home/dot_codex/AGENTS.md.tmpl")"
! grep -q '## Codex Computer Use' <<<"$linux_codex_md" ||
  fail "linux Codex AGENTS.md.tmpl still includes Codex Computer Use section"
! grep -q 'chrome.md' <<<"$linux_codex_md" ||
  fail "linux Codex AGENTS.md.tmpl still references chrome.md"
grep -q '## Codex Computer Use' <<<"$darwin_codex_md" ||
  fail "darwin Codex AGENTS.md.tmpl omitted Codex Computer Use section"

set +e
failure_output="$(CODEX_TEST_UNAME=Darwin bash "$CODEX_TASK" --use nope --prompt "a" 2>&1)"
failure_status=$?
set -e
[ "$failure_status" -eq 2 ] || fail "codex-task accepted an unknown playbook: $failure_status"
grep -q 'unknown playbook: nope (available: chrome computer-use slack)' <<<"$failure_output" ||
  fail "codex-task did not list Darwin playbooks: $failure_output"
set +e
failure_output="$(CODEX_TEST_UNAME=Linux bash "$CODEX_TASK" --use nope --prompt "a" 2>&1)"
failure_status=$?
set -e
[ "$failure_status" -eq 2 ] || fail "codex-task accepted an unknown playbook on Linux: $failure_status"
grep -q 'unknown playbook: nope (available: slack)' <<<"$failure_output" ||
  fail "codex-task did not filter macOS playbooks on Linux: $failure_output"
if bash "$CODEX_TASK" --use ../slack --prompt "a" 2>/dev/null; then
  fail "codex-task accepted a playbook path"
fi
if bash "$CODEX_TASK" --use= --prompt "a" 2>/dev/null; then
  fail "codex-task accepted an empty --use="
fi
if bash "$CODEX_TASK" --resume "" --prompt "a" 2>/dev/null; then
  fail "codex-task accepted an empty --resume"
fi
if bash "$CODEX_TASK" --resume= --prompt "a" 2>/dev/null; then
  fail "codex-task accepted an empty --resume="
fi
if bash "$CODEX_TASK" --prompt-file= 2>/dev/null; then
  fail "codex-task accepted an empty --prompt-file="
fi
[ ! -s "$CODEX_TEST_ARGS" ] || fail "codex-task called codex for invalid arguments"

# OS boundary guard: macOS-only playbooks fail before invoking codex on non-macOS hosts,
# across space-separated, =, short-flag, and --resume combinations, even when macOS playbooks
# are not deployed on Linux.
for linux_args in \
  "--use computer-use" \
  "--use chrome" \
  "--use=computer-use" \
  "--use=chrome" \
  "-u=chrome" \
  "-u=computer-use" \
  "--use slack --use chrome" \
  "--use slack --use computer-use" \
  "--resume thread-123 --use chrome" \
  "--resume=thread-123 --use=computer-use" \
  "-u chrome"; do
  for runner in "$CODEX_TASK" "$CODEX_TASK_LINUX"; do
    : >"$CODEX_TEST_ARGS"
    set +e
    # shellcheck disable=SC2086
    failure_output="$(CODEX_TEST_UNAME=Linux bash "$runner" $linux_args --prompt "a" 2>&1)"
    failure_status=$?
    set -e
    [ "$failure_status" -eq 2 ] || fail "codex-task ($runner) allowed '$linux_args' on Linux: $failure_status"
    [ ! -s "$CODEX_TEST_ARGS" ] || fail "codex-task ($runner) invoked codex for '$linux_args' on Linux"
    grep -q 'macOS-only' <<<"$failure_output" ||
      fail "codex-task OS guard omitted macOS-only notice for '$linux_args': $failure_output"
    grep -q 'agent-browser / playwright-cli' <<<"$failure_output" ||
      fail "codex-task OS guard omitted headless browser alternative for '$linux_args': $failure_output"
    grep -q 'Homeport shared browser' <<<"$failure_output" ||
      fail "codex-task OS guard omitted Homeport shared browser alternative for '$linux_args': $failure_output"
  done
done

printf 'Draft a reply in the thread with the Slack app.\n' >task.md
task_output="$(CODEX_TEST_UNAME=Linux bash "$CODEX_TASK_LINUX" --prompt-file task.md 2>/dev/null)"
grep -q '^Drafted the Slack reply.$' <<<"$task_output" ||
  fail "codex-task stdout lacks the final message: $task_output"
grep -q '^  codex_apps/slack.slack_send_message_draft: 1 completed$' <<<"$task_output" ||
  fail "codex-task did not summarize the Slack call: $task_output"
grep -q '^  node_repl/js: 1 completed, 1 failed$' <<<"$task_output" ||
  fail "codex-task did not count call outcomes: $task_output"
grep -q '^codex-task: session thread-123; run files in ' <<<"$task_output" ||
  fail "codex-task did not report the session and run directory: $task_output"
grep -q -- '^exec --skip-git-repo-check --json --output-last-message [^ ]*/result.md -$' "$CODEX_TEST_ARGS" ||
  fail "codex-task did not read the task from stdin: $(cat "$CODEX_TEST_ARGS")"
! grep -q -- '--model' "$CODEX_TEST_ARGS" || fail "codex-task overrode the configured model"
grep -q 'Draft a reply in the thread with the Slack app.' "$CODEX_TEST_PROMPT" ||
  fail "codex exec stdin lacks the task"
grep -q 'nobody can answer questions' "$CODEX_TEST_PROMPT" ||
  fail "codex exec stdin lacks the non-interactive preamble"
grep -q 'Host OS constraint: this host is Linux, not macOS.' "$CODEX_TEST_PROMPT" ||
  fail "codex exec stdin lacks the Linux OS constraint preamble"
grep -q 'Homeport shared browser when available' "$CODEX_TEST_PROMPT" ||
  fail "codex exec stdin lacks the Homeport shared browser handoff guidance"
! grep -q '<playbook' "$CODEX_TEST_PROMPT" || fail "codex-task added a playbook nobody asked for"
! grep -q 'waiting for confirmation' <<<"$task_output" || fail "codex-task reported a confirmation that was not requested"
first_run_dir="${task_output##*run files in }"
[ -s "$first_run_dir/events.jsonl" ] || fail "codex-task did not keep the events in $first_run_dir"

CODEX_TEST_UNAME=Linux bash "$CODEX_TASK_LINUX" --use slack --prompt "Read channel." >/dev/null 2>&1
grep -q '^<playbook name="slack">$' "$CODEX_TEST_PROMPT" || fail "codex-task did not allow --use slack on Linux"
grep -q 'unless the task explicitly allows dropping attachments' "$CODEX_TEST_PROMPT" ||
  fail "Linux slack playbook prompt omitted attachment-dropping prohibition"
! grep -q 'open -a Slack' "$CODEX_TEST_PROMPT" ||
  fail "Linux slack playbook prompt leaked macOS Slack Desktop steps"

task_output="$(CODEX_TEST_UNAME=Linux bash "$CODEX_TASK" --resume thread-123 --prompt "Send the draft." 2>/dev/null)"
grep -q -- '^exec resume --skip-git-repo-check --json --output-last-message [^ ]*/result.md thread-123 -$' "$CODEX_TEST_ARGS" ||
  fail "codex-task did not resume the session: $(cat "$CODEX_TEST_ARGS")"
[ "${task_output##*run files in }" != "$first_run_dir" ] || fail "codex-task reused a run directory"

CODEX_TEST_UNAME=Darwin bash "$CODEX_TASK" --use=slack --use=chrome --prompt="Attach /tmp/a.png." >/dev/null 2>&1
! grep -q 'Host OS constraint:' "$CODEX_TEST_PROMPT" ||
  fail "darwin codex-task added non-macOS host constraint"
grep -q '^<playbook name="slack">$' "$CODEX_TEST_PROMPT" || fail "codex-task did not add the slack playbook"
grep -q 'slack_complete_file_upload' "$CODEX_TEST_PROMPT" || fail "the slack playbook content is missing"
grep -q '^<playbook name="chrome">$' "$CODEX_TEST_PROMPT" || fail "codex-task did not add a second playbook"
[ "$(grep -n '^<playbook name="slack">$' "$CODEX_TEST_PROMPT" | cut -d: -f1)" -lt \
  "$(grep -n '^<task>$' "$CODEX_TEST_PROMPT" | cut -d: -f1)" ] || fail "codex-task put the playbook after the task"

task_output="$(CODEX_TEST_UNAME=Darwin bash "$CODEX_TASK" --use computer-use --prompt "ASK_FOR_CONFIRMATION" 2>/dev/null)"
grep -q '^codex-task: Codex is waiting for confirmation' <<<"$task_output" ||
  fail "codex-task did not flag the confirmation request: $task_output"
grep -q -- '--resume thread-123 --prompt' <<<"$task_output" ||
  fail "codex-task did not show how to resume after confirmation: $task_output"

set +e
failure_output="$(bash "$CODEX_TASK" --prompt "FAIL_THE_TASK" 2>&1)"
failure_status=$?
set -e
[ "$failure_status" -eq 2 ] || fail "codex-task did not propagate the exit code: $failure_status"
grep -q 'codex exec failed with exit code 2' <<<"$failure_output" ||
  fail "codex-task did not report the failure: $failure_output"
grep -q 'Chrome extension is not connected.' <<<"$failure_output" ||
  fail "codex-task hid the turn error: $failure_output"
grep -q '^  codex_apps/slack.slack_send_message: 1 completed$' <<<"$failure_output" ||
  fail "codex-task hid the calls made before the failure: $failure_output"
grep -q '^codex-task: session thread-123; run files in ' <<<"$failure_output" ||
  fail "codex-task did not point to the failed session: $failure_output"
grep -q -- '--resume thread-123$' <<<"$failure_output" ||
  fail "codex-task did not offer to resume the failed session: $failure_output"

set +e
failure_output="$(bash "$CODEX_TASK" --prompt "SKIP_FINAL_MESSAGE" 2>&1)"
failure_status=$?
set -e
[ "$failure_status" -eq 1 ] || fail "codex-task succeeded without a final message: $failure_status"
grep -q 'Codex returned no final message' <<<"$failure_output" ||
  fail "codex-task did not report the missing final message: $failure_output"

# --- bulk-read-guard -------------------------------------------------------------

run_guard() {
  local tool_name=$1 tool_input=$2
  jq -cn --arg tool_name "$tool_name" --argjson tool_input "$tool_input" --arg cwd "$TMP_DIR/work" '{
    hook_event_name: "PreToolUse",
    tool_name: $tool_name,
    tool_input: $tool_input,
    cwd: $cwd
  }' | bash "$GUARD"
}

assert_denied() {
  local label=$1 output
  output="$(run_guard "$2" "$3")"
  [ -n "$output" ] || fail "$label was passed through instead of denied"
  jq -e '.hookSpecificOutput.permissionDecision == "deny"' <<<"$output" >/dev/null 2>&1 ||
    fail "$label was not denied: $output"
  jq -e '.hookSpecificOutput.permissionDecisionReason | contains("bulk-read --question")' <<<"$output" >/dev/null 2>&1 ||
    fail "$label deny reason does not point to bulk-read: $output"
}

assert_allowed() {
  local label=$1 output
  output="$(run_guard "$2" "$3")"
  [ -z "$output" ] || fail "$label was not passed through: $output"
}

assert_denied "Read of a large file" Read '{"file_path":"'"$TMP_DIR"'/work/big.txt"}'
assert_denied "Read with a limit wider than the threshold" Read '{"file_path":"'"$TMP_DIR"'/work/big.txt","offset":1,"limit":2000}'
assert_allowed "Read with a bounded range" Read '{"file_path":"'"$TMP_DIR"'/work/big.txt","offset":1,"limit":100}'
assert_allowed "Read near the end of a large file" Read '{"file_path":"'"$TMP_DIR"'/work/big.txt","offset":300}'
assert_allowed "Read of a small file" Read '{"file_path":"'"$TMP_DIR"'/work/small.txt"}'
assert_allowed "Read of a binary file" Read '{"file_path":"'"$TMP_DIR"'/work/blob.bin"}'
assert_denied "Read from line 1 of a file just over the threshold" Read '{"file_path":"'"$TMP_DIR"'/work/edge.txt","offset":1}'
assert_allowed "Read from line 2 of a file just over the threshold" Read '{"file_path":"'"$TMP_DIR"'/work/edge.txt","offset":2}'
assert_denied "Read with a non-numeric limit" Read '{"file_path":"'"$TMP_DIR"'/work/big.txt","limit":"all"}'
space_output="$(run_guard Read '{"file_path":"'"$TMP_DIR"'/work/sp ace.txt"}')"
jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$space_output" | grep -qF 'sp\ ace.txt' ||
  fail "deny reason does not shell-quote a path with a space: $space_output"

assert_denied "cat of a large file" Bash '{"command":"cat big.txt"}'
assert_denied "rtk cat of a large file" Bash '{"command":"rtk cat big.txt"}'
assert_denied "cat inside a pipeline" Bash '{"command":"cat big.txt | grep x"}'
assert_denied "cat of files that together exceed the threshold" Bash '{"command":"cat big.txt small.txt"}'
assert_denied "cat reading from stdin redirection" Bash '{"command":"cat < big.txt"}'
assert_denied "cat with an attached stdin redirection" Bash '{"command":"cat <big.txt"}'
assert_denied "cat invoked by absolute path" Bash '{"command":"/bin/cat big.txt"}'
assert_allowed "bounded sed of a large file" Bash "{\"command\":\"sed -n '1,40p' big.txt\"}"
assert_allowed "cat of a small file" Bash '{"command":"cat small.txt | head"}'
assert_allowed "heredoc write into a large file" Bash "{\"command\":\"cat <<'EOF' > big.txt\\nline\\nEOF\"}"
assert_allowed "cat of a missing file" Bash '{"command":"cat nope.txt"}'
assert_allowed "unrelated tool" Write '{"file_path":"'"$TMP_DIR"'/work/big.txt","content":"x"}'

# --- bulk-read-guard with Antigravity CLI input ------------------------------------

run_agy_guard() {
  jq -cn --arg name "$1" --argjson args "$2" --arg cwd "$TMP_DIR/work" '{
    hookEventName: "PreToolUse",
    toolCall: {id: "call_1", name: $name, args: $args},
    stepIdx: 1,
    cwd: $cwd
  }' | bash "$GUARD"
}

assert_agy_denied() {
  local label=$1 output
  output="$(run_agy_guard "$2" "$3")"
  jq -e '.decision == "deny" and (.reason | contains("bulk-read --question") and contains("StartLine/EndLine"))
    and (has("hookSpecificOutput") | not)' <<<"$output" >/dev/null 2>&1 || fail "$label was not denied: $output"
}

assert_agy_allowed() {
  local label=$1 output
  output="$(run_agy_guard "$2" "$3")"
  [ "$output" = '{}' ] || fail "$label was not passed through: $output"
}

assert_agy_denied "read_file of a large file" read_file '{"Path":"'"$TMP_DIR"'/work/big.txt"}'
assert_agy_denied "read_file of a relative path" read_file '{"Path":"big.txt"}'
assert_agy_denied "read_file with a range over the threshold" read_file '{"Path":"big.txt","StartLine":10,"EndLine":390}'
assert_agy_denied "read_file with only a wide EndLine" read_file '{"Path":"big.txt","EndLine":380}'
assert_agy_allowed "read_file with a bounded range" read_file '{"Path":"big.txt","StartLine":10,"EndLine":359}'
assert_agy_allowed "read_file near the end" read_file '{"Path":"big.txt","StartLine":300}'
assert_agy_allowed "read_file by byte offset" read_file '{"Path":"big.txt","ByteOffset":100}'
assert_agy_allowed "read_file of a small file" read_file '{"Path":"small.txt"}'
assert_agy_allowed "read_file of a missing file" read_file '{"Path":"nope.txt"}'
assert_agy_denied "run_command cat of a large file" run_command '{"CommandLine":"cat big.txt","WaitMsBeforeAsync":5000}'
assert_agy_allowed "run_command with a bounded sed" run_command "{\"CommandLine\":\"sed -n '1,40p' big.txt\"}"
assert_agy_allowed "another Antigravity tool" list_dir '{"Path":"big.txt"}'

# --- hooks.json.tmpl ---------------------------------------------------------------
# The Codex template re-reads the deployed file, so it must drop stale guard
# entries and re-add exactly one entry per guard, and rendering its own output must be a
# fixed point.

mkdir -p "$TMP_DIR/home/.codex"
cat >"$TMP_DIR/home/.codex/hooks.json" <<'EOF'
{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"\"$HOME/.local/bin/bulk-read-guard\"","timeout":10}]}],"Stop":[{"hooks":[{"type":"command","command":"keep-me"}]}]}}
EOF
render_hooks() {
  HOME="$TMP_DIR/home" "$CHEZMOI_BIN" execute-template <"$REPO_ROOT/home/dot_codex/hooks.json.tmpl"
}
first_render="$(render_hooks)"
[ "$(jq '[.. | strings | select(contains("bulk-read-guard"))] | length' <<<"$first_render")" -eq 1 ] ||
  fail "hooks.json.tmpl did not render exactly one guard: $first_render"
[ "$(jq '[.hooks.PostToolUse[].hooks[].command | select(contains("long-output-guard"))] | length' <<<"$first_render")" -eq 1 ] ||
  fail "hooks.json.tmpl did not render exactly one long-output-guard: $first_render"
jq -e '.hooks.Stop[0].hooks[0].command == "keep-me"' <<<"$first_render" >/dev/null ||
  fail "hooks.json.tmpl dropped an unrelated hook: $first_render"
printf '%s\n' "$first_render" >"$TMP_DIR/home/.codex/hooks.json"
second_render="$(render_hooks)"
[ "$first_render" = "$second_render" ] || fail "hooks.json.tmpl is not idempotent"

echo "test-delegation: OK"
