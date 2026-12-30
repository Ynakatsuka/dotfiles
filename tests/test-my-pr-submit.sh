#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
submit_script="$repo_root/home/dot_claude/skills/my-pr/scripts/executable_submit-pr.sh"
tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/my-pr-submit.XXXXXX")
trap 'rm -rf "$tmp_dir"' EXIT

mkdir "$tmp_dir/bin"
export GH_CALLS="$tmp_dir/gh-calls"
cat >"$tmp_dir/bin/gh" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$GH_CALLS"
FAKE
chmod +x "$tmp_dir/bin/gh"
export PATH="$tmp_dir/bin:$PATH"

git init --bare -q "$tmp_dir/remote.git"
git init -q -b topic "$tmp_dir/repo"
cd "$tmp_dir/repo"
git config user.name "my-pr test"
git config user.email "my-pr@example.invalid"
git remote add origin "$tmp_dir/remote.git"
printf 'before\n' >"task file.txt"
printf 'before\n' >unrelated.txt
git add .
git commit -qm initial
git push -q origin HEAD

submit() {
  local mode=$1
  shift
  case "$mode" in
    create) bash "$submit_script" "$tmp_dir/body" "$tmp_dir/task-paths" create main "Draft title" "$@" ;;
    edit) bash "$submit_script" "$tmp_dir/body" "$tmp_dir/task-paths" edit 12 "$@" ;;
  esac
}

assert_blocked() {
  local error=$1 mode
  for mode in create edit; do
    if submit "$mode" >"$tmp_dir/output" 2>&1; then
      echo "FAIL: $mode succeeded despite $error" >&2
      exit 1
    fi
    grep -F "$error" "$tmp_dir/output"
    test ! -e "$GH_CALLS"
  done
}

printf 'task file.txt\n' >"$tmp_dir/task-paths"
printf 'Valid body\n' >"$tmp_dir/body"

# A failed writer can leave a real but empty file.
if false >"$tmp_dir/body"; then
  exit 1
fi
assert_blocked 'PR body is missing or blank'
printf ' \n\t\n' >"$tmp_dir/body"
assert_blocked 'PR body is missing or blank'
printf 'Valid body\n' >"$tmp_dir/body"

printf 'changed\n' >"task file.txt"
git add -- "task file.txt"
mkdir "$tmp_dir/hooks"
printf '#!/usr/bin/env bash\nexit 1\n' >"$tmp_dir/hooks/pre-commit"
chmod +x "$tmp_dir/hooks/pre-commit"
if git -c core.hooksPath="$tmp_dir/hooks" commit -qm "blocked commit"; then
  echo 'FAIL: expected the pre-commit hook to reject the commit' >&2
  exit 1
fi
assert_blocked 'Uncommitted task paths'
git commit -qm "commit task"
git update-ref refs/remotes/origin/topic HEAD
assert_blocked 'origin/topic does not match local HEAD'
git push -q origin HEAD

printf 'new\n' >"new task file.txt"
printf 'new task file.txt\n' >>"$tmp_dir/task-paths"
assert_blocked 'Uncommitted task paths'
git add -- "new task file.txt"
git commit -qm "add task file"
git push -q origin HEAD

printf 'unrelated\n' >>unrelated.txt
git add unrelated.txt
printf 'unrelated unstaged\n' >>unrelated.txt
submit create --attach './before.png'
submit edit --attach './after.png'
diff -u - "$GH_CALLS" <<EXPECTED
pr
create
--draft
--base
main
--head
topic
--title
Draft title
--body-file
$tmp_dir/body
--assignee
@me
--attach
./before.png
pr
edit
12
--body-file
$tmp_dir/body
--attach
./after.png
EXPECTED
echo 'test-my-pr-submit: OK'
