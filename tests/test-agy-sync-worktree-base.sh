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
  }
}
JSON

MERGED="$(bash "$MODIFY_SCRIPT" <"$EXISTING_HOOKS")"
jq -e '."orca-status".PreInvocation | length == 1' <<<"$MERGED" >/dev/null ||
  fail "existing orca-status hook was not preserved"
jq -e '."sync-worktree-base".SessionStart | length == 1' <<<"$MERGED" >/dev/null ||
  fail "sync-worktree-base SessionStart hook was not added"
jq -e '."sync-worktree-base".SessionStart[0].command | endswith("/.local/bin/agy-sync-worktree-base")' <<<"$MERGED" >/dev/null ||
  fail "sync-worktree-base command path mismatch"

# Empty input creates valid hooks.json from scratch.
FRESH="$(bash "$MODIFY_SCRIPT" </dev/null)"
jq -e 'keys == ["sync-worktree-base"]' <<<"$FRESH" >/dev/null ||
  fail "empty input did not create sync-worktree-base cleanly"

# Re-running is idempotent.
MERGED_AGAIN="$(bash "$MODIFY_SCRIPT" <<<"$MERGED")"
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
  git -C "$main_clone" add file.txt
  git -C "$main_clone" commit --quiet -m "initial"
  git -C "$main_clone" push --quiet -u origin "$default_branch"
  git -C "$main_clone" remote set-head origin -a >/dev/null 2>&1

  # Push a newer commit from a second clone so main_clone's origin/<base> is stale.
  git clone --quiet "$bare" "$updater" 2>/dev/null
  echo "v2" >"$updater/file.txt"
  git -C "$updater" add file.txt
  git -C "$updater" commit --quiet -m "remote advance"
  git -C "$updater" push --quiet origin "$default_branch"
}

run_hook() {
  local transcript=$1
  shift
  local ws_json
  ws_json="$(printf '%s\n' "$@" | jq -R . | jq -s .)"
  jq -n --arg tp "$transcript" --arg cwd "$1" --argjson ws "$ws_json" '{
    hookEventName: "SessionStart",
    cwd: $cwd,
    conversationId: "conv-1",
    workspacePaths: $ws,
    transcriptPath: $tp,
    artifactDirectoryPath: "/tmp/artifacts",
    modelName: "test-model"
  }' | bash "$HOOK_BIN"
}

APP_TP="/Users/tester/.gemini/antigravity/brain/conv-1/.system_generated/logs/transcript.jsonl"
CLI_TP="/Users/tester/.gemini/antigravity-cli/brain/conv-1/.system_generated/logs/transcript.jsonl"

make_repo "repo-stg" "staging"
make_repo "repo-main" "main"

STG_OLD="$(git -C "$TMP_DIR/repo-stg" rev-parse HEAD)"
STG_LATEST="$(git -C "$TMP_DIR/repo-stg-updater" rev-parse HEAD)"
MAIN_LATEST="$(git -C "$TMP_DIR/repo-main-updater" rev-parse HEAD)"

# 2a. Local mode (main checkout) must be skipped.
OUT="$(run_hook "$APP_TP" "$TMP_DIR/repo-stg")"
assert_eq "{}" "$OUT" "local mode should be a no-op"
assert_eq "$STG_OLD" "$(git -C "$TMP_DIR/repo-stg" rev-parse HEAD)" "local checkout HEAD must stay unchanged"

# 2b. CLI session in a linked worktree must be skipped.
WT_CLI="$TMP_DIR/wt-cli"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/cli-test "$WT_CLI" "$STG_OLD"
OUT="$(run_hook "$CLI_TP" "$WT_CLI")"
assert_eq "{}" "$OUT" "CLI session should be a no-op"
assert_eq "$STG_OLD" "$(git -C "$WT_CLI" rev-parse HEAD)" "CLI worktree HEAD must stay unchanged"

# 2c. App session in a fresh worktree branched from stale staging syncs to latest origin/staging,
#     and fast-forwards unused local staging branch as well.
git -C "$TMP_DIR/repo-stg" checkout --quiet -b feat/main-work
echo "feature work" >"$TMP_DIR/repo-stg/feat.txt"
git -C "$TMP_DIR/repo-stg" add feat.txt
git -C "$TMP_DIR/repo-stg" commit --quiet -m "feature commit on main checkout"
MAIN_FEAT_SHA="$(git -C "$TMP_DIR/repo-stg" rev-parse HEAD)"

WT_FRESH_STG="$TMP_DIR/wt-fresh-stg"
WT_FRESH_MAIN="$TMP_DIR/wt-fresh-main"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/fresh-stg "$WT_FRESH_STG" "$STG_OLD"
git -C "$TMP_DIR/repo-main" worktree add --quiet -b agy/fresh-main "$WT_FRESH_MAIN" HEAD

OUT="$(run_hook "$APP_TP" "$WT_FRESH_STG" "$WT_FRESH_MAIN")"
assert_eq "$STG_LATEST" "$(git -C "$WT_FRESH_STG" rev-parse HEAD)" "fresh staging worktree should sync to origin/staging"
assert_eq "$STG_LATEST" "$(git -C "$TMP_DIR/repo-stg" rev-parse refs/heads/staging)" "local staging should fast-forward"
assert_eq "$MAIN_LATEST" "$(git -C "$WT_FRESH_MAIN" rev-parse HEAD)" "fresh main worktree should sync to origin/main"
jq -e '.injectSteps[0].systemMessage.systemMessage | contains("repo-stg: origin/staging") and contains("repo-main: origin/main")' \
  <<<"$OUT" >/dev/null || fail "sync message missing expected repos: $OUT"

# 2d. App session in a fresh worktree accidentally branched from main checkout's feature HEAD
#     syncs to origin/staging while leaving main checkout's feature commit intact.
WT_FROM_FEAT="$TMP_DIR/wt-from-feat"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/from-feat "$WT_FROM_FEAT" "$MAIN_FEAT_SHA"
OUT="$(run_hook "$APP_TP" "$WT_FROM_FEAT")"
assert_eq "$STG_LATEST" "$(git -C "$WT_FROM_FEAT" rev-parse HEAD)" "fresh worktree from main feature HEAD should sync to origin/staging"
assert_eq "$MAIN_FEAT_SHA" "$(git -C "$TMP_DIR/repo-stg" rev-parse HEAD)" "main checkout feature commit must stay intact"

# 2e. Dirty worktree (e.g. forked with uncommitted edits) must be skipped.
WT_DIRTY="$TMP_DIR/wt-dirty"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/dirty "$WT_DIRTY" "$STG_OLD"
echo "wip" >"$WT_DIRTY/untracked.txt"
OUT="$(run_hook "$APP_TP" "$WT_DIRTY")"
assert_eq "{}" "$OUT" "dirty worktree should be skipped"
assert_eq "$STG_OLD" "$(git -C "$WT_DIRTY" rev-parse HEAD)" "dirty worktree HEAD must stay unchanged"

# 2f. Worktree with an existing commit in HEAD reflog must be skipped.
WT_COMMITTED="$TMP_DIR/wt-committed"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/committed "$WT_COMMITTED" "$STG_OLD"
echo "work" >"$WT_COMMITTED/work.txt"
git -C "$WT_COMMITTED" add work.txt
git -C "$WT_COMMITTED" commit --quiet -m "user work"
COMMITTED_SHA="$(git -C "$WT_COMMITTED" rev-parse HEAD)"
OUT="$(run_hook "$APP_TP" "$WT_COMMITTED")"
assert_eq "{}" "$OUT" "committed worktree should be skipped"
assert_eq "$COMMITTED_SHA" "$(git -C "$WT_COMMITTED" rev-parse HEAD)" "committed worktree HEAD must stay unchanged"

# 2g. Worktree pointing at a unique commit (not an ancestor of origin/staging and not main HEAD)
#     must be skipped (protects forks of another branch's commits).
WT_UNIQUE="$TMP_DIR/wt-unique"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/unique "$WT_UNIQUE" "$COMMITTED_SHA"
OUT="$(run_hook "$APP_TP" "$WT_UNIQUE")"
assert_eq "{}" "$OUT" "worktree on unrelated unique commit should be skipped"
assert_eq "$COMMITTED_SHA" "$(git -C "$WT_UNIQUE" rev-parse HEAD)" "unique commit HEAD must stay unchanged"

# 2h. Worktree whose branch already tracks a non-base upstream must be skipped.
WT_TRACKING="$TMP_DIR/wt-tracking"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b agy/tracking "$WT_TRACKING" "$STG_OLD"
git -C "$WT_TRACKING" push --quiet -u origin agy/tracking
OUT="$(run_hook "$APP_TP" "$WT_TRACKING")"
assert_eq "{}" "$OUT" "worktree tracking non-base upstream should be skipped"
assert_eq "$STG_OLD" "$(git -C "$WT_TRACKING" rev-parse HEAD)" "tracking worktree HEAD must stay unchanged"

# 2i. Orca / Claude / subagent worktree paths must be skipped.
WT_ORCA="$TMP_DIR/orca/workspaces/repo-stg/task-1"
mkdir -p "$(dirname "$WT_ORCA")"
git -C "$TMP_DIR/repo-stg" worktree add --quiet -b orca/task-1 "$WT_ORCA" "$STG_OLD"
OUT="$(run_hook "$APP_TP" "$WT_ORCA")"
assert_eq "{}" "$OUT" "Orca worktree path should be skipped"
assert_eq "$STG_OLD" "$(git -C "$WT_ORCA" rev-parse HEAD)" "Orca worktree HEAD must stay unchanged"

echo "test-agy-sync-worktree-base: OK"
