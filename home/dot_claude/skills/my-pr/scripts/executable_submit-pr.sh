#!/usr/bin/env bash
set -euo pipefail

fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

body_file=${1:?Usage: submit-pr.sh <body-file> <task-paths-file> <create|edit> <arguments>}
task_paths_file=${2:?Provide a file listing the task-owned paths}
mode=${3:?Choose create or edit}
shift 3

case "$mode" in
  create)
    base=${1:?Provide the PR base branch}
    title=${2:?Provide the draft title}
    shift 2
    ;;
  edit)
    pr_number=${1:?Provide the PR number}
    [[ "$pr_number" =~ ^[0-9]+$ ]] || fail "Expected a numeric PR number"
    shift
    ;;
  *) fail "Unknown submission mode: $mode" ;;
esac

attachments=()
while (($#)); do
  [[ "$1" == --attach && $# -ge 2 ]] || fail "Expected --attach <file>"
  attachments+=("$1" "$2")
  shift 2
done

[[ -f "$body_file" && -s "$body_file" ]] &&
  grep -q '[^[:space:]]' "$body_file" || fail "PR body is missing or blank: $body_file"

prefix=$(git rev-parse --show-prefix)
[[ -z "$prefix" ]] || fail "Run from the repository root"
[[ -f "$task_paths_file" ]] || fail "Missing task path list: $task_paths_file"
task_paths=()
while IFS= read -r task_path || [[ -n "$task_path" ]]; do
  if [[ -n "$task_path" ]]; then
    task_paths+=("$task_path")
  fi
done <"$task_paths_file"
[[ -n "${task_paths[0]-}" ]] || fail "List the task-owned paths before submitting"

pending=$(git --literal-pathspecs status --porcelain=v1 --untracked-files=all --ignored --ignore-submodules=none -- "${task_paths[@]}")
[[ -z "$pending" ]] || fail "Uncommitted task paths:"$'\n'"$pending"

branch=$(git symbolic-ref --quiet --short HEAD) || fail "Use the PR head branch"
head=$(git rev-parse --verify HEAD)
ref="refs/heads/$branch"
remote_head=$(git ls-remote --exit-code origin "$ref") || fail "Cannot verify origin/$branch"
[[ "$remote_head" == "$head"$'\t'"$ref" ]] || fail "origin/$branch does not match local HEAD"

if [[ "$mode" == create ]]; then
  exec gh pr create --draft --base "$base" --head "$branch" --title "$title" \
    --body-file "$body_file" --assignee @me ${attachments[@]+"${attachments[@]}"}
fi
exec gh pr edit "$pr_number" --body-file "$body_file" ${attachments[@]+"${attachments[@]}"}
