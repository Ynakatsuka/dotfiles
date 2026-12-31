#!/usr/bin/env bash
# Contract tests for the Codex PostToolUse hook that pages long Git diffs and
# search results. The commands run for real; only Codex itself is simulated.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GUARD="$REPO_ROOT/home/dot_local/bin/executable_long-output-guard"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
PAGE_BYTES=16000

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# Feed a command and its output (a file) to the hook, as Codex does.
run_guard() {
  jq -n --arg command "$1" --rawfile output "$2" \
    '{hook_event_name: "PostToolUse", tool_name: "Bash", tool_input: {command: $command}, tool_response: $output}' |
    bash "$GUARD"
}

reason_of() {
  jq -er 'select(.decision == "block") | .reason' <<<"$1"
}

# Print every command the notice lists, one per line.
next_commands() {
  local listed command ranges range
  listed="$(awk '/^$/ {exit} seen {print} /To read all of it/ {seen = 1}' <<<"$1" |
    sed '/^The order of this output can change/d')"
  command="$(sed '/^Then /d' <<<"$listed")"
  printf '%s\n' "$command"
  ranges="$(sed -n 's/^Then the same command with \(.*\)\.$/\1/p' <<<"$listed")"
  while IFS= read -r range; do
    [ -z "$range" ] || printf '%s\n' "${command% | sed -n *} | sed -n $range"
  done < <(awk '{gsub(/, /, "\n"); print}' <<<"$ranges")
}

page_of() {
  awk 'blank {print} /^$/ && !blank {blank = 1}' <<<"$1" | sed '$d'
}

mkdir -p "$TMP_DIR/work"
cd "$TMP_DIR/work"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
git init -q .
git config user.email test@example.com
git config user.name test
seq -f 'old line %g' 1 1500 >code.txt
printf 'small\n' >small.txt
git add .
git commit -qm base
seq -f 'new line %g 日本語の行' 1 1500 >code.txt
printf 'changed\n' >small.txt

# --- Paging to the end reproduces the whole output -----------------------------------

# Codex hands the hook at most 40,000 bytes: both ends and the total line count.
cut_middle() {
  python3 - "$1" <<'PY'
import sys
path = sys.argv[1]
data = open(path, "rb").read()
if len(data) > 40000:
    head = data[:20000].decode(errors="ignore")
    tail = data[-20000:].decode(errors="ignore")
    lines = data.count(b"\n")
    with open(path, "w") as out:
        out.write(f"Warning: truncated output (original token count: {len(data) // 4})\n")
        out.write(f"Total output lines: {lines}\n\n{head}…{(len(data) - 40000) // 4} tokens truncated…{tail}")
PY
}

# Read like an agent: run each listed command and follow new notices.
read_page() {
  local command=$1 label=$2 output reason next
  pages=$((pages + 1))
  [ "$pages" -le 40 ] || fail "$label: paging does not end"
  bash -c "$command" >"$TMP_DIR/raw" 2>&1 || true
  [ -z "${cut_like_codex:-}" ] || cut_middle "$TMP_DIR/raw"
  output="$(run_guard "$command" "$TMP_DIR/raw")"
  if [ -z "$output" ]; then
    [ "$(wc -c <"$TMP_DIR/raw")" -le "$PAGE_BYTES" ] || fail "$label: a long page passed: $command"
    cat "$TMP_DIR/raw" >>"$TMP_DIR/joined"
    return
  fi
  reason="$(reason_of "$output")" || fail "$label: unexpected hook output: $output"
  [ "$(printf '%s' "$reason" | wc -c)" -le 10000 ] || fail "$label: Codex would cut this notice"
  if grep -q 'start again from line 1' <<<"$reason"; then
    : >"$TMP_DIR/joined"
  else
    page_of "$reason" >>"$TMP_DIR/joined"
  fi
  while IFS= read -r next <&3; do
    read_page "$next" "$label"
  done 3< <(next_commands "$reason")
}

read_all_pages() {
  pages=0
  : >"$TMP_DIR/joined"
  read_page "$1" "$2"
  [ "$pages" -gt 2 ] || fail "$2: expected more than two pages, got $pages"
}

git diff >"$TMP_DIR/expected"
read_all_pages 'git diff' 'git diff'
cmp -s "$TMP_DIR/expected" "$TMP_DIR/joined" || fail "pages of git diff do not add up to the whole diff"

seq -f 'much longer file, line %g' 1 9000 >long.txt
git add -N long.txt
git diff >"$TMP_DIR/expected"
read_all_pages 'git diff' 'git diff with more pages than one notice lists'
cmp -s "$TMP_DIR/expected" "$TMP_DIR/joined" || fail "pages of a very long diff do not add up"

# Codex cuts the output, and later lines are longer than the visible ones suggest.
cut_like_codex=1
seq -f 'much longer file, line %g, with a tail that makes every line here wider than before' 1 2000 >long.txt
git diff >"$TMP_DIR/expected"
read_all_pages 'git diff' 'git diff that Codex cut'
cmp -s "$TMP_DIR/expected" "$TMP_DIR/joined" || fail "pages of a diff that Codex cut do not add up"
cut_like_codex=
git reset -q long.txt

read_all_pages "git diff -- code.txt | grep -E 'old|new'" 'filtered diff'
git diff -- code.txt | grep -E 'old|new' >"$TMP_DIR/expected"
cmp -s "$TMP_DIR/expected" "$TMP_DIR/joined" || fail "pages of a filtered diff do not add up"

if command -v rg >/dev/null 2>&1; then
  mkdir many
  for index in 1 2 3 4 5 6 7 8; do seq -f "hit $index %g" 1 600 >"many/$index.txt"; done
  read_all_pages "rg -n 'hit|miss' many" 'rg'
  rg --sort path -n 'hit|miss' many >"$TMP_DIR/expected"
  cmp -s "$TMP_DIR/expected" "$TMP_DIR/joined" || fail "pages of rg do not add up"
fi

# --- What the notice says ------------------------------------------------------------

git diff >"$TMP_DIR/raw"
total="$(wc -l <"$TMP_DIR/raw" | tr -d ' ')"
reason="$(reason_of "$(run_guard 'git diff' "$TMP_DIR/raw")")"
grep -Eq "Showing lines 1-[0-9]+ of $total; omitted: lines [0-9]+ and later" <<<"$reason" ||
  fail "notice does not report the shown range and the total: $(head -3 <<<"$reason")"
grep -q '^\[omitted: lines [0-9]* and later\]$' <<<"$reason" || fail "page does not end with the omission"

# Each listed range fills most of a page, so a full read takes few calls.
[ "$(next_commands "$reason" | wc -l | tr -d ' ')" -le $((($(wc -c <"$TMP_DIR/raw") - 8000) / PAGE_BYTES + 2)) ] ||
  fail "the notice lists more pages than needed: $(next_commands "$reason")"

# Continuing a page keeps the original line numbers.
page_command="{ git diff; } 2>&1 | sed -n '401,\$p'"
bash -c "$page_command" >"$TMP_DIR/raw"
reason="$(reason_of "$(run_guard "$page_command" "$TMP_DIR/raw")")"
grep -q "Showing lines 401-[0-9]* of $total;" <<<"$reason" || fail "a later page restarted the numbering: $(head -1 <<<"$reason")"
[ "$(next_commands "$reason" | head -1 | grep -o 'sed -n' | wc -l | tr -d ' ')" -eq 1 ] || fail "page commands nest"

# Codex cut the middle: keep the head and Codex's own total.
{
  printf 'Warning: truncated output (original token count: 49500)\nTotal output lines: 9000\n\n'
  seq -f 'head line %g' 1 1200
  printf 'head line 12…39500 tokens truncated…tail\n'
  seq -f 'tail line %g' 1 1200
} >"$TMP_DIR/raw"
reason="$(reason_of "$(run_guard 'git diff' "$TMP_DIR/raw")")"
grep -q 'Showing lines 1-[0-9]* of 9000;' <<<"$reason" || fail "the total before Codex's cut was lost: $(head -1 <<<"$reason")"
[ "$(page_of "$reason" | head -1)" = 'head line 1' ] || fail "Codex's warning was counted as output"
! grep -q 'tail line' <<<"$reason" || fail "lines after Codex's cut were numbered as if contiguous"

{
  printf 'Warning: truncated output (original token count: 502500)\n... 961424 bytes omitted ...\n\n'
  seq -f 'head line %g' 1 1200
  printf 'x…252152 tokens truncated…y\n'
} >"$TMP_DIR/raw"
reason="$(reason_of "$(run_guard 'git diff' "$TMP_DIR/raw")")"
grep -q 'unknown total (over 1 MiB; count it with `| wc -l`)' <<<"$reason" ||
  fail "an unknown total was not reported as unknown: $(head -1 <<<"$reason")"

# One line longer than a page is read by bytes, without splitting a character.
python3 -c 'print("あ" * 12000)' >wide.txt
grep あ wide.txt >"$TMP_DIR/raw"
reason="$(reason_of "$(run_guard 'grep あ wide.txt' "$TMP_DIR/raw")")"
shown="$(sed -n 's/.*the first \([0-9]*\) bytes of line 1 of 1;.*/\1/p' <<<"$reason")"
[ -n "$shown" ] || fail "a wide line was not paged by bytes: $(head -1 <<<"$reason")"
{
  page_of "$reason" | tr -d '\n'
  for step in 0 1 2; do
    bash -c "$(next_commands "$reason" | head -1 | sed "s/tail -c +[0-9]*/tail -c +$((shown + 1 + step * PAGE_BYTES))/")"
  done
} >"$TMP_DIR/joined"
cmp -s "$TMP_DIR/raw" "$TMP_DIR/joined" || fail "byte pages of a wide line do not add up"

# --- Passes through ------------------------------------------------------------------

seq -f 'some output line %g' 1 2000 >"$TMP_DIR/raw"
assert_passed() {
  local output
  output="$(run_guard "$1" "${2:-$TMP_DIR/raw}")"
  [ -z "$output" ] || fail "should pass through: $1"
}
assert_paged() {
  local output
  output="$(run_guard "$1" "$TMP_DIR/raw")"
  [ -n "$output" ] || fail "should be paged: $1"
}

head -c "$PAGE_BYTES" "$TMP_DIR/raw" >"$TMP_DIR/at-limit"
assert_passed 'git diff' "$TMP_DIR/at-limit"
assert_passed 'make test'
assert_passed 'sed -n 1,2000p code.txt'
# Running these again could change something, so the notice must not suggest it.
assert_passed 'git diff --check && make test'
assert_passed 'git diff > out.txt; cat out.txt'
assert_passed 'rg x "$(make list)"'
assert_passed 'rg x $(make list)'
assert_passed 'find . -name "*.tmp" -delete'
assert_passed "sed -i 's/a/b/' code.txt; git diff"
assert_passed 'rg x | sort -o out.txt'
assert_passed "rg x | sed 'w saved'"
assert_passed "rg x | sed -n 's/a/b/gw saved'"
assert_passed "rg x | sed '1,5w saved'"
assert_passed 'git diff & make test'
assert_passed 'rg -l x | xargs rm'

# A command too long to fit in the notice with any output is left to Codex.
assert_passed "rg $(printf 'pattern%.0s' $(seq 1 1500))"

assert_paged 'git --no-pager -C /tmp/repo diff HEAD~1'
assert_paged 'cd sub && git show HEAD 2>/dev/null'
assert_paged 'rtk git log -p'
assert_paged "rg -n 'a|b;c && d > e' src | head -2000"
assert_paged 'grep -rn foo\|bar .'
assert_paged 'gh pr diff 12'
assert_paged "git diff | sed -n '1,900p'"

# rg output that is already ordered continues from the next line.
reason="$(reason_of "$(run_guard 'rg --sort path x' "$TMP_DIR/raw")")"
! grep -q 'start again' <<<"$reason" || fail "sorted rg output was restarted"
reason="$(reason_of "$(run_guard "rg 'x; rg y' a; rg z b" "$TMP_DIR/raw")")"
[ "$(next_commands "$reason")" = "{ rg --sort path 'x; rg y' a; rg --sort path z b; } 2>&1 | sed -n '1,\$p'" ] ||
  fail "rg was not sorted outside quotes only: $(next_commands "$reason")"

echo "test-long-output-guard: OK"
