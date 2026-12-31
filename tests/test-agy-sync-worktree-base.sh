#!/usr/bin/env bash
# Regression tests for Antigravity App SessionStart worktree base sync hook
# and its chezmoi modify_hooks.json.tmpl merge script.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK_BIN="$REPO_ROOT/home/dot_local/bin/executable_agy-sync-worktree-base"
MODIFY_TMPL="$REPO_ROOT/home/dot_gemini/config/modify_hooks.json.tmpl"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_eq() {
  local expected=$1 actual=$2 label=$3
  if [[ "$expected" != "$actual" ]]; then
    fail "$label: expected '$expected', got '$actual'"
  fi
}

# Prefer /bin/bash when available so macOS Bash 3.2 `set -u` behavior is exercised.
BASH_TEST_BIN="/bin/bash"
if [[ ! -x "$BASH_TEST_BIN" ]]; then
  BASH_TEST_BIN="$(command -v bash)"
fi

# --- 1. Test chezmoi modify_hooks.json.tmpl merge behavior -------------------
CHEZMOI_BIN="$(command -v chezmoi)" || fail "chezmoi is required"
CHEZMOI_CONFIG="$TMP_DIR/chezmoi.toml"
: >"$CHEZMOI_CONFIG"

MODIFY_SCRIPT="$TMP_DIR/modify_hooks.sh"
"$CHEZMOI_BIN" --config "$CHEZMOI_CONFIG" --source "$REPO_ROOT" \
  execute-template <"$MODIFY_TMPL" >"$MODIFY_SCRIPT"

EXISTING_HOOKS="$TMP_DIR/existing-hooks.json"
cat >"$EXISTING_HOOKS" <<'JSON'
{
  "orca-status": {
    "PreInvocation": [
      {
        "type": "command",
        "command": "/bin/sh '/Users/example/.orca/agent-hooks/antigravity-hook.sh'",
        "timeout": 10
      }
    ]
  },
  "other-tool": {
    "PreInvocation": [
      {
        "type": "command",
        "command": "/Users/example/other-hook.sh"
      }
    ]
  }
}
JSON

MERGED="$("$BASH_TEST_BIN" "$MODIFY_SCRIPT" <"$EXISTING_HOOKS")"
jq -e '."other-tool".PreInvocation | length == 1' <<<"$MERGED" >/dev/null ||
  fail "existing hook group was not preserved"
jq -e 'has("orca-status") | not' <<<"$MERGED" >/dev/null ||
  fail "retired orca-status hook was kept"
jq -e '."sync-worktree-base".SessionStart | length == 1' <<<"$MERGED" >/dev/null ||
  fail "sync-worktree-base SessionStart hook was not added"
jq -e '."sync-worktree-base".SessionStart[0].command | endswith("/.local/bin/agy-sync-worktree-base")' <<<"$MERGED" >/dev/null ||
  fail "sync-worktree-base command path mismatch"
jq -e '."bulk-read-guard".PreToolUse | length == 1 and .[0].matcher == "read_file|run_command"
  and (.[0].hooks[0].command | endswith("/.local/bin/bulk-read-guard"))' <<<"$MERGED" >/dev/null ||
  fail "bulk-read-guard was not registered for the read and shell tools"

# Empty or whitespace-only input creates valid hooks.json from scratch.
FRESH="$("$BASH_TEST_BIN" "$MODIFY_SCRIPT" </dev/null)"
jq -e 'keys == ["bulk-read-guard", "sync-worktree-base"]' <<<"$FRESH" >/dev/null ||
  fail "empty input did not create the managed hooks cleanly"

WHITESPACE_FRESH="$(printf '  \t\n  ' | "$BASH_TEST_BIN" "$MODIFY_SCRIPT")"
jq -e 'keys == ["bulk-read-guard", "sync-worktree-base"]' <<<"$WHITESPACE_FRESH" >/dev/null ||
  fail "whitespace-only input did not create the managed hooks cleanly"

# Non-object JSON input must fail instead of silently emitting broken output.
if printf '[]\n' | "$BASH_TEST_BIN" "$MODIFY_SCRIPT" >/dev/null 2>&1; then
  fail "array JSON input should fail"
fi

# Re-running is idempotent.
MERGED_AGAIN="$("$BASH_TEST_BIN" "$MODIFY_SCRIPT" <<<"$MERGED")"
assert_eq "$(jq -S . <<<"$MERGED")" "$(jq -S . <<<"$MERGED_AGAIN")" "modify_hooks idempotency"

# --- 2. Set up bare remote (default branch = staging) + primary clone --------
export GIT_AUTHOR_NAME="Test User"
export GIT_AUTHOR_EMAIL="test@example.com"
export GIT_COMMITTER_NAME="Test User"
export GIT_COMMITTER_EMAIL="test@example.com"

make_repo() {
  local name=$1 default_branch=$2
  local bare="$TMP_DIR/${name}.git"
  local main_clone="$TMP_DIR/${name}"
  local updater="$TMP_DIR/${name}-updater"

  git init --bare --quiet "$bare"
  git -C "$bare" symbolic-ref HEAD "refs/heads/$default_branch"

  git clone --quiet "$bare" "$main_clone" 2>/dev/null
  git -C "$main_clone" checkout --quiet -b "$default_branch"
  echo "v1" >"$main_clone/file.txt"
  echo "ignored-collision.txt" >"$main_clone/.gitignore"
  git -C "$main_clone" add file.txt .gitignore
  git -C "$main_clone" commit --quiet -m "initial"
  git -C "$main_clone" push --quiet -u origin "$default_branch"
  git -C "$main_clone" remote set-head origin -a >/dev/null 2>&1

  # Push a newer commit from a second clone so main_clone's origin/<base> is stale.
  git clone --quiet "$bare" "$updater" 2>/dev/null
  echo "v2" >"$updater/file.txt"
  echo "from-remote" >"$updater/ignored-collision.txt"
  git -C "$updater" add -f file.txt ignored-collision.txt
  git -C "$updater" commit --quiet -m "remote advance"
  git -C "$updater" push --quiet origin "$default_branch"
}

run_hook() {
  local transcript=$1
  shift
  local ws_json="[]"
  local cwd=""
  if [[ "$#" -gt 0 ]]; then
    cwd="$1"
    ws_json="$(printf '%s\n' "$@" | jq -R . | jq -s .)"
  fi
  jq -n --arg tp "$transcript" --arg cwd "$cwd" --argjson ws "$ws_json" '{
    hookEventName: "SessionStart",
    cwd: $cwd,
    conversationId: "conv-1",
    workspacePaths: $ws,
    transcriptPath: $tp,
    artifactDirectoryPath: "/tmp/artifacts",
    modelName: "test-model"
  }' | "$BASH_TEST_BIN" "$HOOK_BIN"
}

APP_TP="/Users/tester/.gemini/antigravity/brain/conv-1/.system_generated/logs/transcript.jsonl"
CLI_TP="/Users/tester/.gemini/antigravity-cli/brain/conv-1/.system_generated/logs/transcript.jsonl"

make_repo "repo-stg" "staging"
make_repo "repo-main" "main"

STG_OLD="$(git -C "$TMP_DIR/repo-stg" rev-parse HEAD)"
STG_LATEST="$(git -C "$TMP_DIR/repo-stg-updater" rev-parse HEAD)"
MAIN_LATEST="$(git -C "$TMP_DIR/repo-main-updater" rev-parse HEAD)"

# 2a. Empty workspacePaths must be a clean no-op under macOS Bash 3.2 set -u.
OUT="$(run_hook "$APP_TP")"
assert_eq "{}" "$OUT" "empty workspacePaths should be a no-op"

# 2b. Local mode (main checkout) must be skipped.
OUT="$(run_hook "$APP_TP" "$TMP_DIR/repo-stg")"
assert_eq "{}" "$OUT" "local mode should be a no-op"
assert_eq "$STG_OLD" "$(git -C "$TMP_DIR/repo-stg" rev-parse HEAD)" "local checkout HEAD must stay unchanged"

# 2c. CLI session in a linked worktree must be skipped.
WT_CLI="$TMP_DIR/wt-cli"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/cli-test "$WT_CLI" "$STG_OLD"
OUT="$(run_hook "$CLI_TP" "$WT_CLI")"
assert_eq "{}" "$OUT" "CLI session should be a no-op"
assert_eq "$STG_OLD" "$(git -C "$WT_CLI" rev-parse HEAD)" "CLI worktree HEAD must stay unchanged"

# 2d. Skipping an unrelated worktree must NOT advance the shared local staging branch.
git -C "$TMP_DIR/repo-stg" checkout --quiet -b feat/main-work
echo "feature work" >"$TMP_DIR/repo-stg/feat.txt"
git -C "$TMP_DIR/repo-stg" add feat.txt
git -C "$TMP_DIR/repo-stg" commit --quiet -m "feature commit on main checkout"
MAIN_FEAT_SHA="$(git -C "$TMP_DIR/repo-stg" rev-parse HEAD)"

WT_COMMITTED="$TMP_DIR/wt-committed"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/committed "$WT_COMMITTED" "$STG_OLD"
echo "work" >"$WT_COMMITTED/work.txt"
git -C "$WT_COMMITTED" add work.txt
git -C "$WT_COMMITTED" commit --quiet -m "user work"
COMMITTED_SHA="$(git -C "$WT_COMMITTED" rev-parse HEAD)"

WT_UNIQUE="$TMP_DIR/wt-unique"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/unique "$WT_UNIQUE" "$COMMITTED_SHA"
OUT="$(run_hook "$APP_TP" "$WT_UNIQUE")"
assert_eq "{}" "$OUT" "worktree on unrelated unique commit should be skipped"
assert_eq "$COMMITTED_SHA" "$(git -C "$WT_UNIQUE" rev-parse HEAD)" "unique commit HEAD must stay unchanged"
assert_eq "$STG_OLD" "$(git -C "$TMP_DIR/repo-stg" rev-parse refs/heads/staging)" "shared local staging must not advance on skip"

# 2e. Detached main checkout HEAD must NOT authorize dropping commits on a branch worktree.
git -C "$TMP_DIR/repo-stg" checkout --quiet --detach "$COMMITTED_SHA"
WT_DETACHED_MAIN="$TMP_DIR/wt-detached-main"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/detached-main "$WT_DETACHED_MAIN" "$COMMITTED_SHA"
OUT="$(run_hook "$APP_TP" "$WT_DETACHED_MAIN")"
assert_eq "{}" "$OUT" "detached main checkout must not trigger reset"
assert_eq "$COMMITTED_SHA" "$(git -C "$WT_DETACHED_MAIN" rev-parse HEAD)" "detached main worktree HEAD must stay unchanged"
git -C "$TMP_DIR/repo-stg" checkout --quiet feat/main-work

# 2f. Untracked files under status.showUntrackedFiles=no must still block sync.
WT_UNTRACKED_CFG="$TMP_DIR/wt-untracked-cfg"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/untracked-cfg "$WT_UNTRACKED_CFG" "$STG_OLD"
git -C "$WT_UNTRACKED_CFG" config --worktree status.showUntrackedFiles no 2>/dev/null ||
  git -C "$WT_UNTRACKED_CFG" config status.showUntrackedFiles no
echo "local-untracked" >"$WT_UNTRACKED_CFG/keep-me.txt"
OUT="$(run_hook "$APP_TP" "$WT_UNTRACKED_CFG")"
assert_eq "{}" "$OUT" "untracked file under status.showUntrackedFiles=no should block sync"
assert_eq "$STG_OLD" "$(git -C "$WT_UNTRACKED_CFG" rev-parse HEAD)" "worktree HEAD must stay unchanged"
assert_eq "local-untracked" "$(cat "$WT_UNTRACKED_CFG/keep-me.txt")" "untracked file must remain intact"
git -C "$TMP_DIR/repo-stg" config --unset status.showUntrackedFiles 2>/dev/null || true

# 2g. Ignored file colliding with a file added on remote must not be overwritten.
WT_IGNORED_COLLIDE="$TMP_DIR/wt-ignored-collide"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/ignored-collide "$WT_IGNORED_COLLIDE" "$STG_OLD"
echo "my-local-secret" >"$WT_IGNORED_COLLIDE/ignored-collision.txt"
OUT="$(run_hook "$APP_TP" "$WT_IGNORED_COLLIDE")"
assert_eq "$STG_OLD" "$(git -C "$WT_IGNORED_COLLIDE" rev-parse HEAD)" "ignored collision must block update"
assert_eq "my-local-secret" "$(cat "$WT_IGNORED_COLLIDE/ignored-collision.txt")" "ignored file must not be overwritten"
jq -e '.injectSteps[0].systemMessage.systemMessage | contains("collides with an added file")' \
  <<<"$OUT" >/dev/null || fail "expected collision warning message: $OUT"

# 2h. App session in fresh worktrees syncs to latest origin/staging and origin/main,
#     and advances unused local staging branch after sync succeeds.
WT_FRESH_STG="$TMP_DIR/wt-fresh-stg"
WT_FRESH_MAIN="$TMP_DIR/wt-fresh-main"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/fresh-stg "$WT_FRESH_STG" "$STG_OLD"
git -C "$TMP_DIR/repo-main" worktree add --quiet -b agy/fresh-main "$WT_FRESH_MAIN" HEAD

OUT="$(run_hook "$APP_TP" "$WT_FRESH_STG" "$WT_FRESH_MAIN")"
assert_eq "$STG_LATEST" "$(git -C "$WT_FRESH_STG" rev-parse HEAD)" "fresh staging worktree should sync to origin/staging"
assert_eq "$STG_LATEST" "$(git -C "$TMP_DIR/repo-stg" rev-parse refs/heads/staging)" "local staging should fast-forward after sync"
assert_eq "$MAIN_LATEST" "$(git -C "$WT_FRESH_MAIN" rev-parse HEAD)" "fresh main worktree should sync to origin/main"
jq -e '.injectSteps[0].systemMessage.systemMessage | contains("repo-stg: origin/staging") and contains("repo-main: origin/main")' \
  <<<"$OUT" >/dev/null || fail "sync message missing expected repos: $OUT"

# 2i. App session in a fresh worktree branched from main checkout's named feature HEAD
#     syncs to origin/staging while leaving main checkout's feature commit intact.
WT_FROM_FEAT="$TMP_DIR/wt-from-feat"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/from-feat "$WT_FROM_FEAT" "$MAIN_FEAT_SHA"
OUT="$(run_hook "$APP_TP" "$WT_FROM_FEAT")"
assert_eq "$STG_LATEST" "$(git -C "$WT_FROM_FEAT" rev-parse HEAD)" "fresh worktree from main feature HEAD should sync to origin/staging"
assert_eq "$MAIN_FEAT_SHA" "$(git -C "$TMP_DIR/repo-stg" rev-parse HEAD)" "main checkout feature commit must stay intact"

# 2j. Worktree tracking a non-base remote branch must be skipped even after prune.
WT_TRACKING="$TMP_DIR/wt-tracking"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/tracking "$WT_TRACKING" "$STG_OLD"
git -C "$WT_TRACKING" push --quiet -u origin agy/tracking
git -C "$WT_TRACKING" push --quiet origin --delete agy/tracking
git -C "$WT_TRACKING" fetch --quiet --prune origin
OUT="$(run_hook "$APP_TP" "$WT_TRACKING")"
assert_eq "{}" "$OUT" "worktree tracking pruned non-base upstream should be skipped"
assert_eq "$STG_OLD" "$(git -C "$WT_TRACKING" rev-parse HEAD)" "tracking worktree HEAD must stay unchanged"

# 2k. *-worktree/ (manual gw-create-worktree) paths must be skipped.
WT_MANUAL="$TMP_DIR/repo-stg-worktree/manual-task"
mkdir -p "$(dirname "$WT_MANUAL")"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b manual/task "$WT_MANUAL" "$STG_OLD"
OUT="$(run_hook "$APP_TP" "$WT_MANUAL")"
assert_eq "{}" "$OUT" "manual -worktree path should be skipped"
assert_eq "$STG_OLD" "$(git -C "$WT_MANUAL" rev-parse HEAD)" "manual -worktree HEAD must stay unchanged"

# 2l. Failing git status/reflog must skip safely instead of treating output as clean.
FAKE_BIN="$TMP_DIR/fake-bin"
mkdir -p "$FAKE_BIN"
REAL_GIT="$(command -v git)"
cat >"$FAKE_BIN/git" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "status" || "\$arg" == "reflog" ]]; then
    exit 1
  fi
done
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$FAKE_BIN/git"

WT_FAIL_CHECK="$TMP_DIR/wt-fail-check"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/fail-check "$WT_FAIL_CHECK" "$STG_OLD"
OUT="$(PATH="$FAKE_BIN:$PATH" run_hook "$APP_TP" "$WT_FAIL_CHECK")"
assert_eq "{}" "$OUT" "failing git status/reflog must skip safely"
assert_eq "$STG_OLD" "$(git -C "$WT_FAIL_CHECK" rev-parse HEAD)" "HEAD must stay unchanged when checks fail"

echo "test-agy-sync-worktree-base: OK"
