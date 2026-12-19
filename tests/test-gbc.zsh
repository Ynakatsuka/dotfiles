#!/usr/bin/env zsh
# Exercise gbc against temporary repositories with a fake fzf.

set -eu

repo_root=${0:A:h:h}
source "$repo_root/home/private_dot_config/zsh/git-worktree.zsh"

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/gbc-test.XXXXXX")
trap 'rm -rf "$tmp_dir"' EXIT
output="$tmp_dir/output"

fail() {
    print -u2 -- "FAIL: $*"
    [[ ! -f "$output" ]] || cat "$output" >&2
    exit 1
}

# The fake fzf records the candidates and selects the branches in TEST_SELECT.
mkdir "$tmp_dir/bin"
cat > "$tmp_dir/bin/fzf" <<'EOS'
#!/bin/sh
cat > "$TEST_CANDIDATES"
for branch in $TEST_SELECT; do
    grep " $branch\$" "$TEST_CANDIDATES"
done
EOS
chmod +x "$tmp_dir/bin/fzf"
export PATH="$tmp_dir/bin:$PATH"
export TEST_CANDIDATES="$tmp_dir/candidates" TEST_SELECT=''
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 LC_ALL=C
export GIT_AUTHOR_NAME='gbc test' GIT_AUTHOR_EMAIL='gbc@example.invalid'
export GIT_COMMITTER_NAME='gbc test' GIT_COMMITTER_EMAIL='gbc@example.invalid'

git init -q --bare "$tmp_dir/origin.git"
git init -q "$tmp_dir/repo"
cd "$tmp_dir/repo"
git checkout -q -b main
git commit -q --allow-empty -m 'initial commit'
git remote add origin "$tmp_dir/origin.git"
git push -q origin main

has_branch() {
    git show-ref --verify --quiet "refs/heads/$1"
}

create_unmerged_branch() {
    git checkout -q -b "$1" main
    git commit -q --allow-empty -m "only on $1"
    git checkout -q main
}

run_gbc() {
    TEST_SELECT="$1" gbc > "$output" 2>&1
}

# Branches checked out in any worktree are not offered.
git branch merged
git worktree add -q -b in-worktree "$tmp_dir/linked"
create_unmerged_branch unmerged
create_unmerged_branch other
run_gbc 'merged unmerged' <<< $'y\nn' || fail 'gbc failed when the force removal was declined'
[[ "$(sort "$TEST_CANDIDATES")" == $'[L]   merged\n[L]   other\n[L]   unmerged' ]] ||
    fail "unexpected candidates: $(<"$TEST_CANDIDATES")"

# Declining keeps the unmerged branch, and git's reason and the target are shown.
if has_branch merged; then fail 'the merged branch was not deleted'; fi
has_branch unmerged || fail 'an unmerged branch was deleted after declining'
grep -Fq 'not fully merged' "$output" || fail "git's error was hidden"
grep -Fq 'only on unmerged' "$output" || fail 'the force removal target was not shown'

# No input keeps the branch at either prompt.
run_gbc unmerged <<< 'y' || fail 'gbc failed without an answer to the force removal'
has_branch unmerged || fail 'an unmerged branch was deleted without an answer'
run_gbc unmerged < /dev/null || fail 'gbc failed without input'
has_branch unmerged || fail 'an unmerged branch was deleted without input'

# Confirming deletes only the selected branch.
run_gbc unmerged <<< $'y\ny' || fail 'gbc failed after confirming the force removal'
if has_branch unmerged; then fail 'the confirmed branch was not deleted'; fi
has_branch other || fail 'an unselected branch was deleted'

# A failed fetch is reported, and local cleanup still works.
git remote set-url origin "$tmp_dir/missing.git"
git branch merged
run_gbc merged <<< 'y' || fail 'gbc failed after a fetch error'
grep -Fq 'missing.git' "$output" || fail "git fetch's error was hidden"
grep -Fq 'git fetch --prune に失敗しました' "$output" || fail 'the fetch failure was not reported'
if has_branch merged; then fail 'the merged branch was not deleted after a fetch error'; fi

print 'test-gbc: OK'
