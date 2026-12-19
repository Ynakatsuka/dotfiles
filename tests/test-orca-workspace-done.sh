#!/usr/bin/env bash
# Verify which Orca CLI orca-workspace-done calls. On Linux, a bare `orca` is the
# GNOME screen reader and must never run.
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
script="$repo_root/home/dot_local/bin/executable_orca-workspace-done"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/orca-workspace-done-test.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

mkdir "$test_dir/bin"
printf '#!/bin/sh\nprintf "%%s\\n" "$TEST_OS"\n' >"$test_dir/bin/uname"
for name in orca orca-ide orca-dev orca-custom; do
  # shellcheck disable=SC2016
  printf '#!/bin/sh\nprintf "%%s\\n" "${0##*/} $*" >>"$TEST_LOG"\n' >"$test_dir/bin/$name"
done
chmod +x "$test_dir/bin/"*

run() {
  : >"$test_dir/log"
  env -u ORCA_CLI_COMMAND -u ORCA_DEV_REPO_ROOT PATH="$test_dir/bin:$PATH" \
    TEST_LOG="$test_dir/log" ORCA_WORKTREE_ID=wt-1 "$@" bash "$script" >/dev/null
}

assert_called() {
  local expected="$1 worktree set --worktree id:wt-1 --workspace-status completed --json"
  [[ "$(cat "$test_dir/log")" == "$expected" ]] || fail "expected '$expected', got '$(cat "$test_dir/log")'"
}

run TEST_OS=Linux
assert_called orca-ide
run TEST_OS=Darwin
assert_called orca
run TEST_OS=Linux ORCA_DEV_REPO_ROOT=/src/orca
assert_called orca-dev
run TEST_OS=Linux ORCA_CLI_COMMAND=orca-custom
assert_called orca-custom

if run TEST_OS=Linux ORCA_CLI_COMMAND=orca-missing 2>"$test_dir/err"; then
  fail 'a missing Orca CLI succeeded'
fi
grep -Fq 'Orca CLI not found in PATH: orca-missing' "$test_dir/err" || fail 'the missing CLI was not named'
[[ ! -s "$test_dir/log" ]] || fail 'another Orca CLI ran instead of the missing one'

printf 'test-orca-workspace-done: OK\n'
