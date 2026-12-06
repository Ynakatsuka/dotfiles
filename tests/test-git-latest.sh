#!/usr/bin/env bash

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO_ROOT/home/dot_local/bin/executable_git-latest"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

commit_file() {
  local repo=$1 name=$2
  printf '%s\n' "$name" >"$repo/$name"
  git -C "$repo" add "$name"
  git -C "$repo" commit --quiet -m "$name"
}

assert_ref() {
  local repo=$1 ref=$2 expected=$3
  [ "$(git -C "$repo" rev-parse "$ref")" = "$(git -C "$repo" rev-parse "$expected")" ] ||
    fail "$ref in $repo does not match $expected"
}

assert_branch() {
  local repo=$1 expected=$2
  [ "$(git -C "$repo" branch --show-current)" = "$expected" ] ||
    fail "current branch in $repo is '$(git -C "$repo" branch --show-current)', expected '$expected'"
}

# Expose git-latest on PATH so git invokes it as `git latest` / `git sync`.
mkdir -p "$TMP_DIR/bin"
cp "$SCRIPT" "$TMP_DIR/bin/git-latest"
chmod +x "$TMP_DIR/bin/git-latest"
export PATH="$TMP_DIR/bin:$PATH"

ORIGIN="$TMP_DIR/origin.git"
SEED="$TMP_DIR/seed"
REPO="$TMP_DIR/repo"
WT="$TMP_DIR/wt-staging"

git init --quiet --bare -b staging "$ORIGIN"
git init --quiet -b staging "$SEED"
git -C "$SEED" remote add origin "$ORIGIN"
commit_file "$SEED" base
git -C "$SEED" push --quiet origin staging staging:dev staging:release

git clone --quiet "$ORIGIN" "$REPO"
git -C "$REPO" switch --quiet -c feature

# 1. `git sync` (--no-switch) updates default branch `staging` without switching.
commit_file "$SEED" remote-1
git -C "$SEED" push --quiet origin staging
out=$(git -C "$REPO" -c alias.sync='latest --no-switch' sync)
assert_branch "$REPO" feature
assert_ref "$REPO" refs/heads/staging refs/remotes/origin/staging
grep -Fq "staging:" <<<"$out" || fail "unexpected sync output: $out"

# Re-running when up to date reports up to date.
out=$(git -C "$REPO" -c alias.sync='latest --no-switch' sync)
grep -Fq "staging: up to date" <<<"$out" || fail "expected up to date output, got: $out"

# 2. Same-name tag does not make refspec ambiguous, and `origin/` prefix works.
git -C "$REPO" tag staging "$(git -C "$REPO" rev-parse refs/heads/staging)"
commit_file "$SEED" remote-2
git -C "$SEED" push --quiet origin staging
git -C "$REPO" latest --no-switch origin/staging >/dev/null
assert_branch "$REPO" feature
assert_ref "$REPO" refs/heads/staging refs/remotes/origin/staging
git -C "$REPO" tag -d staging >/dev/null

# 3. `git latest` from another branch fast-forwards local `staging` and switches.
commit_file "$SEED" remote-3
git -C "$SEED" push --quiet origin staging
git -C "$REPO" latest >/dev/null
assert_branch "$REPO" staging
assert_ref "$REPO" refs/heads/staging refs/remotes/origin/staging
[ -f "$REPO/remote-3" ] || fail "working tree missing remote-3 after git latest"

# 4. `git latest` and `git sync` while already on `staging` fast-forward via merge.
commit_file "$SEED" remote-4
git -C "$SEED" push --quiet origin staging
git -C "$REPO" latest >/dev/null
assert_branch "$REPO" staging
assert_ref "$REPO" refs/heads/staging refs/remotes/origin/staging
[ -f "$REPO/remote-4" ] || fail "working tree missing remote-4 after on-branch git latest"

commit_file "$SEED" remote-5
git -C "$SEED" push --quiet origin staging
git -C "$REPO" latest --no-switch >/dev/null
assert_branch "$REPO" staging
[ -f "$REPO/remote-5" ] || fail "working tree missing remote-5 after on-branch git sync"

# 5. Missing local branches: `git latest` switches with tracking, `--no-switch` creates without switching.
git -C "$REPO" latest dev >/dev/null
assert_branch "$REPO" dev
assert_ref "$REPO" refs/heads/dev refs/remotes/origin/dev
[ "$(git -C "$REPO" rev-parse --abbrev-ref 'dev@{upstream}')" = "origin/dev" ] ||
  fail "dev upstream was not set to origin/dev"

git -C "$REPO" latest --no-switch release >/dev/null
assert_branch "$REPO" dev
assert_ref "$REPO" refs/heads/release refs/remotes/origin/release
[ "$(git -C "$REPO" rev-parse --abbrev-ref 'release@{upstream}')" = "origin/release" ] ||
  fail "release upstream was not set to origin/release"

# 6. Fresh `git init && git remote add origin` (no tracking refs yet) resolves default branch.
FRESH="$TMP_DIR/fresh"
git init --quiet -b tmp "$FRESH"
git -C "$FRESH" remote add origin "$ORIGIN"
git -C "$FRESH" latest >/dev/null
assert_branch "$FRESH" staging
assert_ref "$FRESH" refs/heads/staging refs/remotes/origin/staging
[ "$(git -C "$FRESH" symbolic-ref refs/remotes/origin/HEAD)" = "refs/remotes/origin/staging" ] ||
  fail "fresh repo did not set refs/remotes/origin/HEAD"

# Missing origin/HEAD in an existing clone also resolves via remote HEAD.
git -C "$REPO" remote set-head origin -d >/dev/null
commit_file "$SEED" remote-6
git -C "$SEED" push --quiet origin staging
git -C "$REPO" latest --no-switch >/dev/null
assert_branch "$REPO" dev
assert_ref "$REPO" refs/heads/staging refs/remotes/origin/staging
[ "$(git -C "$REPO" symbolic-ref refs/remotes/origin/HEAD)" = "refs/remotes/origin/staging" ] ||
  fail "existing repo did not restore refs/remotes/origin/HEAD"

# 7. Ahead-only local branch fails consistently both on-branch and off-branch.
git -C "$REPO" switch --quiet staging
commit_file "$REPO" local-only
LOCAL_SHA=$(git -C "$REPO" rev-parse refs/heads/staging)

if git -C "$REPO" latest --no-switch >/dev/null 2>&1; then
  fail "ahead-only on-branch git sync succeeded unexpectedly"
fi
if git -C "$REPO" latest >/dev/null 2>&1; then
  fail "ahead-only on-branch git latest succeeded unexpectedly"
fi
assert_branch "$REPO" staging
[ "$(git -C "$REPO" rev-parse refs/heads/staging)" = "$LOCAL_SHA" ] ||
  fail "ahead-only on-branch staging moved"

git -C "$REPO" switch --quiet dev
if git -C "$REPO" latest --no-switch >/dev/null 2>&1; then
  fail "ahead-only off-branch git sync succeeded unexpectedly"
fi
assert_branch "$REPO" dev
[ "$(git -C "$REPO" rev-parse refs/heads/staging)" = "$LOCAL_SHA" ] ||
  fail "ahead-only off-branch staging moved"

# Diverged local branch also fails without losing commits (on-branch and off-branch).
commit_file "$SEED" remote-7
git -C "$SEED" push --quiet origin staging

git -C "$REPO" switch --quiet staging
if git -C "$REPO" latest >/dev/null 2>&1; then
  fail "diverged on-branch git latest succeeded unexpectedly"
fi
assert_branch "$REPO" staging
[ "$(git -C "$REPO" rev-parse refs/heads/staging)" = "$LOCAL_SHA" ] ||
  fail "diverged on-branch staging moved"

git -C "$REPO" switch --quiet dev
if git -C "$REPO" latest --no-switch >/dev/null 2>&1; then
  fail "diverged off-branch git sync succeeded unexpectedly"
fi
if git -C "$REPO" latest >/dev/null 2>&1; then
  fail "diverged off-branch git latest succeeded unexpectedly"
fi
assert_branch "$REPO" dev
[ "$(git -C "$REPO" rev-parse refs/heads/staging)" = "$LOCAL_SHA" ] ||
  fail "diverged off-branch staging moved"

# Reset staging back to origin/staging for worktree check.
git -C "$REPO" branch --quiet -f staging refs/remotes/origin/staging

# 8. Branch checked out in another worktree is safely refused.
git -C "$REPO" worktree add --quiet "$WT" staging
commit_file "$SEED" remote-8
git -C "$SEED" push --quiet origin staging
if git -C "$REPO" latest --no-switch >/dev/null 2>&1; then
  fail "updating branch checked out in another worktree succeeded unexpectedly"
fi
assert_branch "$REPO" dev
[ ! -f "$WT/remote-8" ] || fail "other worktree working tree was modified"
git -C "$REPO" worktree remove "$WT"

# 9. Wildcard branch input is rejected before fetching any ref.
rm -f "$REPO/.git/FETCH_HEAD"
REFS_BEFORE=$(git -C "$REPO" show-ref)
if git -C "$REPO" latest '*' >/dev/null 2>&1; then
  fail "wildcard branch name succeeded unexpectedly"
fi
[ ! -e "$REPO/.git/FETCH_HEAD" ] || fail "wildcard branch triggered a fetch"
[ "$(git -C "$REPO" show-ref)" = "$REFS_BEFORE" ] || fail "wildcard branch mutated refs"

# 10. Missing remote branch and invalid flags fail.
if git -C "$REPO" latest nope >/dev/null 2>&1; then
  fail "missing remote branch succeeded unexpectedly"
fi
if git -C "$REPO" latest --unknown >/dev/null 2>&1; then
  fail "unknown flag succeeded unexpectedly"
fi

# 11. Explicit-path aliases work even when git-latest is not on PATH.
PATH_WITHOUT_BIN=${PATH#"$TMP_DIR/bin:"}
PATH="$PATH_WITHOUT_BIN" git -C "$REPO" \
  -c "alias.sync=!$TMP_DIR/bin/git-latest --no-switch" \
  sync >/dev/null
assert_branch "$REPO" dev
assert_ref "$REPO" refs/heads/staging refs/remotes/origin/staging

echo "test-git-latest: OK"
