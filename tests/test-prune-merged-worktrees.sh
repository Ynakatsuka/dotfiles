#!/usr/bin/env bash
# Check which linked worktrees prune-merged-worktrees removes and which it keeps.

set -euo pipefail

repo_root=$(git rev-parse --show-toplevel)
prune_script="$repo_root/home/dot_local/bin/executable_prune-merged-worktrees"
tmp_dir=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/prune-merged-worktrees-test.XXXXXX")" && pwd -P)
trap 'rm -rf "$tmp_dir"' EXIT

remote="$tmp_dir/remote.git"
main_repo="$tmp_dir/ghq/github.com/example/app"
worktrees="$tmp_dir/worktrees"
fake_bin="$tmp_dir/bin"
fixtures="$tmp_dir/fixtures"
orca_rm_log="$tmp_dir/orca-rm.log"
# Far enough ahead that git metadata written by this test counts as idle.
now_epoch=$(($(date +%s) + 10 * 24 * 60 * 60))

mkdir -p "$fake_bin" "$fixtures/gh" "$worktrees"
git init -q --bare -b staging "$remote"
git init -q -b staging "$main_repo"
git -C "$main_repo" config user.email test@example.com
git -C "$main_repo" config user.name Test
git -C "$main_repo" remote add origin git@github.com:example/app.git
git -C "$main_repo" config "url.$remote.insteadOf" git@github.com:example/app.git
printf 'base\n' >"$main_repo/README.md"
git -C "$main_repo" add README.md
git -C "$main_repo" commit -qm initial
git -C "$main_repo" push -q origin staging
git -C "$main_repo" remote set-head origin staging
# Like a repository-level ignore, keep nested worktrees out of the parent status.
printf '.tmp/\n' >>"$main_repo/.git/info/exclude"

add_worktree() {
  local name=$1 path=${2:-$worktrees/$1}
  git -C "$main_repo" worktree add -qb "$name" "$path" staging
  printf '%s\n' "$name" >"$path/$name.txt"
  git -C "$path" add "$name.txt"
  git -C "$path" commit -qm "$name"
  git -C "$path" push -q origin "$name"
}

pr_fixture() {
  local branch=$1 state=$2 oid=$3
  printf '[{"number":1,"state":"%s","headRefOid":"%s"}]\n' "$state" "$oid" >"$fixtures/gh/$branch.json"
}

# Landed through a merge into the default branch.
add_worktree merged-into-default
git -C "$main_repo" merge -q --no-edit merged-into-default
git -C "$main_repo" push -q origin staging

# Landed through a squash merge, so only the pull request contains HEAD.
add_worktree squash-merged
pr_fixture squash-merged MERGED "$(git -C "$worktrees/squash-merged" rev-parse HEAD)"

add_worktree pr-open
pr_fixture pr-open OPEN "$(git -C "$worktrees/pr-open" rev-parse HEAD)"

# A commit pushed after the pull request closed is in no finished pull request.
add_worktree ahead-of-pr
pr_fixture ahead-of-pr CLOSED "$(git -C "$worktrees/ahead-of-pr" rev-parse HEAD)"
printf 'after\n' >"$worktrees/ahead-of-pr/after.txt"
git -C "$worktrees/ahead-of-pr" add after.txt
git -C "$worktrees/ahead-of-pr" commit -qm after
git -C "$worktrees/ahead-of-pr" push -q origin ahead-of-pr

git -C "$main_repo" worktree add -q --detach "$worktrees/detached-landed" staging
git -C "$main_repo" worktree add -qb untracked-file "$worktrees/untracked-file" staging
printf 'scratch\n' >"$worktrees/untracked-file/scratch.txt"
for name in orca-pinned orca-live orca-recent orca-removable process-cwd excluded-bench outer; do
  git -C "$main_repo" worktree add -qb "$name" "$worktrees/$name" staging
done
# A dirty worktree nested inside a removable one keeps its parent.
git -C "$main_repo" worktree add -qb inner "$worktrees/outer/.tmp/inner" staging
printf 'scratch\n' >"$worktrees/outer/.tmp/inner/scratch.txt"
# A registered worktree whose .git file no longer points at git metadata.
git -C "$main_repo" worktree add -qb broken-checkout "$worktrees/broken-checkout" staging
printf 'gitdir: %s\n' "$tmp_dir/missing" >"$worktrees/broken-checkout/.git"

orca_entry() {
  local name=$1 pinned=$2 live=$3 activity_ms=$4
  printf '{"path":"%s","isPinned":%s,"liveTerminalCount":%s,"lastActivityAt":%s}' \
    "$worktrees/$name" "$pinned" "$live" "$activity_ms"
}
cat >"$fixtures/orca-ps.json" <<JSON
{"ok":true,"result":{"worktrees":[
  $(orca_entry orca-pinned true 0 0),
  $(orca_entry orca-live false 1 0),
  $(orca_entry orca-recent false 0 $((now_epoch * 1000))),
  $(orca_entry orca-removable false 0 0)
]}}
JSON

cat >"$fake_bin/gh" <<SH
#!/usr/bin/env bash
[[ -z "\${FAKE_GH_FAIL:-}" ]] || { echo 'gh: network down' >&2; exit 1; }
[[ "\$*" == *"-R example/app"* ]] || { echo "unexpected gh args: \$*" >&2; exit 2; }
while [[ \$# -gt 0 ]]; do
  if [[ "\$1" == --head ]]; then branch=\$2; fi
  shift
done
cat "$fixtures/gh/\$branch.json" 2>/dev/null || echo '[]'
SH
cat >"$fake_bin/orca" <<SH
#!/usr/bin/env bash
case "\$1 \$2" in
  "worktree ps") cat "$fixtures/orca-ps.json" ;;
  "worktree rm")
    path=\${4#path:}
    printf '%s\n' "\$path" >>"$orca_rm_log"
    git -C "$main_repo" worktree remove "\$path"
    echo '{"ok":true}' ;;
  *) echo "unexpected orca args: \$*" >&2; exit 2 ;;
esac
SH
cat >"$fake_bin/lsof" <<SH
#!/usr/bin/env bash
printf 'p1\nn%s\n' "$worktrees/process-cwd/sub"
SH
# ghq lists the main repository, one of its linked worktrees, and a leftover
# directory whose worktree metadata is gone.
leftover="$tmp_dir/ghq/github.com/example/app-worktree/leftover"
mkdir -p "$leftover"
printf 'gitdir: %s\n' "$main_repo/.git/worktrees/leftover" >"$leftover/.git"
cat >"$fake_bin/ghq" <<SH
#!/usr/bin/env bash
printf '%s\n' "$main_repo" "$worktrees/pr-open" "$leftover"
SH
chmod +x "$fake_bin/gh" "$fake_bin/orca" "$fake_bin/lsof" "$fake_bin/ghq"

run_prune() {
  PATH="$fake_bin:$PATH" python3 "$prune_script" \
    --exclude '*/excluded-*' \
    --now-epoch "$now_epoch" \
    --verbose "$@"
}

removed=(merged-into-default squash-merged detached-landed orca-removable)
kept=(pr-open ahead-of-pr untracked-file orca-pinned orca-live orca-recent process-cwd excluded-bench outer outer/.tmp/inner broken-checkout)

# A failed lookup must stop the run before anything is removed.
if FAKE_GH_FAIL=1 run_prune --apply >"$tmp_dir/failed.out" 2>&1; then
  echo 'expected a gh failure to fail the run' >&2
  exit 1
fi
grep -q 'network down' "$tmp_dir/failed.out" || {
  cat "$tmp_dir/failed.out" >&2
  exit 1
}
for name in "${removed[@]}" "${kept[@]}"; do
  [[ -d "$worktrees/$name" ]] || {
    echo "removed $name despite the gh failure" >&2
    exit 1
  }
done

run_prune >"$tmp_dir/dry-run.out"
for name in "${removed[@]}" "${kept[@]}"; do
  [[ -d "$worktrees/$name" ]] || {
    echo "dry run removed $name" >&2
    exit 1
  }
done
grep -qx 'DRY-RUN candidates=4 inspected=15' "$tmp_dir/dry-run.out" || {
  cat "$tmp_dir/dry-run.out" >&2
  exit 1
}
grep -q "^SKIP not-a-git-checkout $leftover:" "$tmp_dir/dry-run.out" || {
  echo 'leftover directory was not reported' >&2
  exit 1
}

run_prune --apply >"$tmp_dir/apply.out"
for name in "${removed[@]}"; do
  if [[ -e "$worktrees/$name" ]]; then
    echo "did not remove $name" >&2
    cat "$tmp_dir/apply.out" >&2
    exit 1
  fi
done
for name in "${kept[@]}"; do
  [[ -d "$worktrees/$name" ]] || {
    echo "removed kept worktree $name" >&2
    exit 1
  }
done

expect_reason() {
  grep -qx "$1 $worktrees/$2" "$tmp_dir/apply.out" || {
    echo "missing '$1' for $2" >&2
    cat "$tmp_dir/apply.out" >&2
    exit 1
  }
}
expect_reason 'REMOVED in-origin/staging' merged-into-default
expect_reason 'REMOVED pr-1-merged' squash-merged
expect_reason 'KEEP not-landed' pr-open
expect_reason 'KEEP not-landed' ahead-of-pr
expect_reason 'KEEP uncommitted-changes' untracked-file
expect_reason 'KEEP orca-pinned' orca-pinned
expect_reason 'KEEP orca-live-terminal' orca-live
expect_reason 'KEEP recently-active' orca-recent
expect_reason 'KEEP process-cwd' process-cwd
expect_reason 'KEEP excluded' excluded-bench
expect_reason 'KEEP contains-kept-worktree' outer
expect_reason 'KEEP broken-checkout' broken-checkout
# Orca deregisters its own worktrees; plain git removes the rest.
[[ "$(cat "$orca_rm_log" 2>/dev/null)" == "$worktrees/orca-removable" ]] || {
  echo 'orca-removable was not removed through orca worktree rm' >&2
  exit 1
}

printf 'test-prune-merged-worktrees: OK\n'
