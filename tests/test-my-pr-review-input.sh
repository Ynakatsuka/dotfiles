#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
if (($# > 1)); then
  echo "Usage: test-my-pr-review-input.sh [my-pr-skill-root]" >&2
  exit 1
fi
skill_root=${1:-"$repo_root/home/dot_claude/skills/my-pr"}
resolve_skill_script() {
  local script_name=$1
  local source_path="$skill_root/scripts/executable_${script_name}"
  local deployed_path="$skill_root/scripts/$script_name"

  if [[ -f "$source_path" && ! -e "$deployed_path" ]]; then
    printf '%s\n' "$source_path"
    return
  fi
  if [[ -f "$deployed_path" && ! -e "$source_path" ]]; then
    printf '%s\n' "$deployed_path"
    return
  fi
  echo "ERROR: expected exactly one my-pr script path: $source_path or $deployed_path" >&2
  return 1
}

split_script=$(resolve_skill_script split-review-chunks.sh)
runner_script=$(resolve_skill_script run-codex-review.sh)
prepare_script=$(resolve_skill_script prepare-review-artifacts.sh)
context_script=$(resolve_skill_script prepare-pr-context.sh)
reviewer_b_input_builder=$(resolve_skill_script prepare-reviewer-b-input.sh)
prompts_script=$(resolve_skill_script prepare-review-prompts.sh)
reviewer_b_runner=$(resolve_skill_script run-claude-review.sh)
reviewer_b_validator=$(resolve_skill_script validate-reviewer-b-output.sh)
reviewer_b_schema="$skill_root/assets/claude-review-result.schema.json"
reviewer_b_agent="$repo_root/home/dot_claude/agents/my-pr-reviewer.md"
claude_settings="$repo_root/home/.chezmoitemplates/claude-settings.json"

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/my-pr-review-test.XXXXXX")
trap 'rm -rf "$tmp_dir"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_file_contains() {
  local file=$1
  local pattern=$2
  grep -Fq -- "$pattern" "$file" || fail "$file does not contain: $pattern"
}

assert_file_not_contains() {
  local file=$1
  local pattern=$2
  if grep -Fq -- "$pattern" "$file"; then
    fail "$file unexpectedly contains: $pattern"
  fi
}

test_chunking() {
  local test_repo="$tmp_dir/repo with space"
  local artifact_dir
  local artifact_env
  local base_ref

  mkdir -p "$test_repo"
  git -C "$test_repo" init -q
  git -C "$test_repo" config user.name "Test User"
  git -C "$test_repo" config user.email "test@example.com"
  printf 'base\n' >"$test_repo/base.txt"
  git -C "$test_repo" add base.txt
  git -C "$test_repo" commit -qm "chore: add base"
  base_ref=$(git -C "$test_repo" rev-parse HEAD)

  mkdir -p "$test_repo/docs" "$test_repo/src"
  for file in "docs/alpha.md" "docs/beta.md" "src/file one.txt" "src/file-two.txt" "src/日本語.txt"; do
    awk -v prefix="$file" 'BEGIN {
      for (line = 1; line <= 16; line++) {
        printf "%s line %02d ", prefix, line
        for (column = 1; column <= 45; column++) {
          printf "abcdefghij"
        }
        printf "\n"
      }
    }' >"$test_repo/$file"
  done
  git -C "$test_repo" add docs src
  git -C "$test_repo" commit -qm "test: add review fixtures"

  artifact_env=$(
    cd "$test_repo"
    /bin/bash "$prepare_script" "$base_ref" 2>"$tmp_dir/prepare-error.txt"
  )
  [[ "$artifact_env" == /*/artifact.env ]] ||
    fail "prepare script did not return an absolute artifact env path: $artifact_env"
  artifact_dir=$(dirname "$artifact_env")
  (
    unset MY_PR_ARTIFACT_DIR MY_PR_ARTIFACT_ENV MY_PR_REVIEW_BYTES
    # shellcheck source=/dev/null
    source "$artifact_env"
    printf '%s\n' "$MY_PR_REVIEW_BYTES" >"$tmp_dir/review-bytes.txt"
  )
  [[ "$(cat "$tmp_dir/review-bytes.txt")" =~ ^[1-9][0-9]*$ ]] || fail "review byte count was not exported"
  assert_file_contains "$artifact_dir/changed-files.txt" "src/日本語.txt"

  mkdir -p "$tmp_dir/fake-bin"
  cat >"$tmp_dir/fake-bin/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-} ${2:-}" == "pr view" ]]; then
  echo "no pull requests found for branch" >&2
  exit 1
fi
echo "unexpected gh invocation: $*" >&2
exit 2
EOF
  chmod +x "$tmp_dir/fake-bin/gh"
  (
    cd "$test_repo"
    env -u MY_PR_ARTIFACT_DIR -u MY_PR_ARTIFACT_ENV \
      PATH="$tmp_dir/fake-bin:$PATH" \
      /bin/bash "$context_script" "$artifact_env" >"$tmp_dir/context-output.txt"
  )
  [[ "$(cat "$tmp_dir/context-output.txt")" == "$artifact_env" ]] ||
    fail "context script did not return the artifact env path"
  assert_file_contains "$artifact_env" "export MY_PR_CONTEXT="
  assert_file_contains "$artifact_dir/pr-context.md" "State: no existing PR"

  (
    cd "$test_repo"
    env -u MY_PR_ARTIFACT_DIR -u MY_PR_BASE_REF \
      MY_PR_REVIEW_CHUNK_MAX_BYTES=20000 \
      /bin/bash "$split_script" "$artifact_env" >"$tmp_dir/chunk-output.txt"
  )
  [[ "$(cat "$tmp_dir/chunk-output.txt")" == "$artifact_env" ]] ||
    fail "chunk script did not return the artifact env path"
  assert_file_contains "$artifact_env" "export MY_PR_CHUNK_MANIFEST="

  local manifest="$artifact_dir/chunks/manifest.txt"
  [[ -s "$manifest" ]] || fail "chunk manifest is empty"
  local chunk_count
  chunk_count=$(wc -l <"$manifest" | tr -d ' ')
  ((chunk_count >= 4)) || fail "expected at least four byte-bounded chunks, got $chunk_count"

  while read -r chunk_id chunk_lines chunk_path; do
    [[ -n "$chunk_id" && -n "$chunk_lines" && -n "$chunk_path" ]] || fail "invalid manifest row"
    local bytes
    bytes=$(wc -c <"$chunk_path" | tr -d ' ')
    ((bytes <= 20000)) || fail "chunk $chunk_id exceeds byte limit: $bytes"
  done <"$manifest"

  cmp -s "$artifact_dir/chunks/all-covered.txt" "$artifact_dir/chunks/expected-covered.txt" ||
    fail "chunk coverage mismatch"
  assert_file_contains "$artifact_dir/chunks/all-covered.txt" "src/file one.txt"

  if (
    cd "$test_repo"
    env -u MY_PR_ARTIFACT_DIR -u MY_PR_BASE_REF \
      MY_PR_REVIEW_CHUNK_MAX_BYTES=196609 \
      /bin/bash "$split_script" "$artifact_env" \
      >"$tmp_dir/raised-chunk-cap-output.txt" 2>"$tmp_dir/raised-chunk-cap-error.txt"
  ); then
    fail "raised chunk cap unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/raised-chunk-cap-error.txt" "8193 through 196608"

  awk 'BEGIN { for (i = 1; i <= 11000; i++) print "+0123456789" }' >"$test_repo/docs/oversized.md"
  git -C "$test_repo" add docs/oversized.md
  git -C "$test_repo" commit -qm "test: add oversized review fixture"
  local oversized_artifact
  local oversized_env
  oversized_env=$(
    cd "$test_repo"
    /bin/bash "$prepare_script" "$base_ref" 2>"$tmp_dir/oversized-prepare-error.txt"
  )
  oversized_artifact=$(dirname "$oversized_env")
  (
    cd "$test_repo"
    env -u MY_PR_ARTIFACT_DIR -u MY_PR_BASE_REF \
      /bin/bash "$split_script" "$oversized_env" \
      >"$tmp_dir/oversized-file-output.txt" 2>"$tmp_dir/oversized-file-error.txt"
  )
  assert_file_contains "$oversized_artifact/chunks/all-covered.txt" "docs/oversized.md"
  [[ ! -s "$oversized_artifact/chunks/skipped-files.txt" ]] ||
    fail "a file below the raised default limit was skipped"

  awk 'BEGIN { for (i = 1; i <= 22000; i++) print "+0123456789" }' >"$test_repo/docs/too-large.json"
  git -C "$test_repo" add docs/too-large.json
  git -C "$test_repo" commit -qm "test: add skipped review fixture"
  local skipped_artifact
  local skipped_env
  skipped_env=$(
    cd "$test_repo"
    /bin/bash "$prepare_script" "$base_ref" 2>"$tmp_dir/skipped-prepare-error.txt"
  )
  skipped_artifact=$(dirname "$skipped_env")
  (
    cd "$test_repo"
    env -u MY_PR_ARTIFACT_DIR -u MY_PR_BASE_REF \
      /bin/bash "$split_script" "$skipped_env" \
      >"$tmp_dir/skipped-file-output.txt" 2>"$tmp_dir/skipped-file-error.txt"
  )
  assert_file_contains "$skipped_artifact/chunks/skipped-files.txt" "docs/too-large.json"
  assert_file_contains "$skipped_artifact/chunks/skipped-files-summary.txt" "bytes: docs/too-large.json"
  assert_file_contains "$skipped_artifact/chunks/all-covered.txt" "docs/oversized.md"
  assert_file_not_contains "$skipped_artifact/chunks/all-covered.txt" "docs/too-large.json"
  assert_file_contains "$tmp_dir/skipped-file-error.txt" "skipping oversized file diff"

  local skipped_only_repo="$tmp_dir/skipped only repo"
  local skipped_only_base
  local skipped_only_artifact
  local skipped_only_env
  mkdir -p "$skipped_only_repo"
  git -C "$skipped_only_repo" init -q
  git -C "$skipped_only_repo" config user.name "Test User"
  git -C "$skipped_only_repo" config user.email "test@example.com"
  printf 'base\n' >"$skipped_only_repo/base.txt"
  git -C "$skipped_only_repo" add base.txt
  git -C "$skipped_only_repo" commit -qm "chore: add base"
  skipped_only_base=$(git -C "$skipped_only_repo" rev-parse HEAD)
  awk 'BEGIN { for (i = 1; i <= 22000; i++) print "+0123456789" }' >"$skipped_only_repo/only-large.json"
  git -C "$skipped_only_repo" add only-large.json
  git -C "$skipped_only_repo" commit -qm "test: add only skipped fixture"
  skipped_only_env=$(
    cd "$skipped_only_repo"
    /bin/bash "$prepare_script" "$skipped_only_base" 2>"$tmp_dir/skipped-only-prepare-error.txt"
  )
  skipped_only_artifact=$(dirname "$skipped_only_env")
  (
    cd "$skipped_only_repo"
    env -u MY_PR_ARTIFACT_DIR -u MY_PR_BASE_REF \
      /bin/bash "$split_script" "$skipped_only_env" \
      >"$tmp_dir/skipped-only-output.txt" 2>"$tmp_dir/skipped-only-error.txt"
  )
  [[ ! -s "$skipped_only_artifact/chunks/manifest.txt" ]] ||
    fail "an all-skipped diff unexpectedly produced review chunks"
  [[ ! -s "$skipped_only_artifact/chunks/reviewable-files.txt" ]] ||
    fail "an all-skipped diff unexpectedly produced reviewable files"
  assert_file_contains "$skipped_only_artifact/chunks/skipped-files.txt" "only-large.json"

  local newline_file=$'src/line\nbreak.txt'
  printf 'newline path\n' >"$test_repo/$newline_file"
  git -C "$test_repo" add -- "$newline_file"
  git -C "$test_repo" commit -qm "test: add unsupported newline path"
  if (
    cd "$test_repo"
    /bin/bash "$prepare_script" "$base_ref" \
      >"$tmp_dir/newline-output.txt" 2>"$tmp_dir/newline-error.txt"
  ); then
    fail "newline-containing file path unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/newline-error.txt" "does not support file names containing newlines"
}

write_fake_codex() {
  local fake="$tmp_dir/fake-codex"
  cat >"$fake" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

output_file=
printf '%s\n' "$@" >"${FAKE_ARGS:?}"
while (($# > 0)); do
  case "$1" in
    -o)
      output_file=$2
      shift 2
      ;;
    --output-schema|-c|--sandbox)
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done
[[ -n "$output_file" ]]
if [[ "${FAKE_IGNORE_TAIL:-0}" == "1" ]]; then
  head -n 25 >"${FAKE_CAPTURE:?}"
else
  cat >"${FAKE_CAPTURE:?}"
fi
if [[ -n "${FAKE_EXIT_CODE:-}" ]]; then
  exit "$FAKE_EXIT_CODE"
fi
if [[ "${FAKE_NO_RESULT:-0}" == "1" ]]; then
  exit 0
fi

receipt=$(grep '^MY_PR_END_RECEIPT ' "$FAKE_CAPTURE" | tail -n 1 || true)
reviewer=${receipt#* reviewer=}
reviewer=${reviewer%% *}
chunk_id=${receipt#* chunk_id=}
chunk_id=${chunk_id%% *}
chunk_count=${receipt#* chunk_count=}
chunk_count=${chunk_count%% *}
context_sha=${receipt#* context_sha256_prefix=}
context_sha=${context_sha%% *}
diff_sha=${receipt#* diff_sha256_prefix=}
diff_sha=${diff_sha%% *}
end_nonce=${receipt#* end_nonce=}
end_nonce=${end_nonce%% *}
if [[ "${FAKE_BAD_RECEIPT:-0}" == "1" ]]; then
  diff_sha=000000000000
fi

if [[ "${FAKE_SHORT_MARKDOWN:-0}" == "1" ]]; then
  review_markdown='# Review'
elif [[ "$reviewer" == "A" ]]; then
  review_markdown='# Simplify Review

## Required
- none

## Recommended
- none

## Not needed
- none'
else
  review_markdown='## PR understanding
- complete

## Findings
- none'
fi

jq -n \
  --arg reviewer "$reviewer" \
  --arg chunk_id "$chunk_id" \
  --argjson chunk_count "$chunk_count" \
  --arg context_sha "$context_sha" \
  --arg diff_sha "$diff_sha" \
  --arg end_nonce "$end_nonce" \
  --arg status "${FAKE_STATUS:-COMPLETE}" \
  --arg review_markdown "$review_markdown" \
  '{
    status: $status,
    reviewer: $reviewer,
    chunk_id: $chunk_id,
    chunk_count: $chunk_count,
    context_sha256_prefix: $context_sha,
    diff_sha256_prefix: $diff_sha,
    end_nonce: $end_nonce,
    saw_context_end: true,
    saw_diff_end: true,
    review_markdown: $review_markdown
  }' >"$output_file"
EOF
  chmod +x "$fake"
  printf '%s\n' "$fake"
}

test_runner() {
  local artifact_dir="$tmp_dir/runner artifacts"
  local prompt_file="$artifact_dir/reviewer-prompt.md"
  local context_file="$artifact_dir/pr-context.md"
  local diff_file="$artifact_dir/review.diff"
  local fake_codex
  local canonical_artifact_dir

  mkdir -p "$artifact_dir"
  canonical_artifact_dir=$(cd "$artifact_dir" && pwd -P)
  unset MY_PR_ARTIFACT_DIR
  printf 'Review the supplied input and report findings.\n' >"$prompt_file"
  awk 'BEGIN { for (i = 1; i <= 300; i++) print "context line " i " 日本語" }' >"$context_file"
  awk 'BEGIN { for (i = 1; i <= 500; i++) print "+diff line " i " abcdefghijklmnopqrstuvwxyz" }' >"$diff_file"
  fake_codex=$(write_fake_codex)

  MY_PR_CODEX_BIN="$fake_codex" \
    FAKE_ARGS="$tmp_dir/reviewer-a-args.txt" \
    FAKE_CAPTURE="$tmp_dir/reviewer-a-input.md" \
    /bin/bash "$runner_script" reviewer-a full 1 "$prompt_file" "$context_file" "$diff_file" \
    >"$tmp_dir/reviewer-a-output.txt"

  assert_file_contains "$tmp_dir/reviewer-a-args.txt" "multi_agent"
  assert_file_contains "$tmp_dir/reviewer-a-args.txt" "multi_agent_v2"
  assert_file_contains "$tmp_dir/reviewer-a-args.txt" "hooks"
  assert_file_contains "$tmp_dir/reviewer-a-args.txt" "plugins"
  assert_file_contains "$tmp_dir/reviewer-a-args.txt" "remote_plugin"
  assert_file_contains "$tmp_dir/reviewer-a-args.txt" "mcp_servers={}"
  assert_file_contains "$tmp_dir/reviewer-a-args.txt" 'model_reasoning_effort="medium"'
  assert_file_contains "$tmp_dir/reviewer-a-input.md" "context line 300 日本語"
  assert_file_contains "$tmp_dir/reviewer-a-input.md" "+diff line 500 abcdefghijklmnopqrstuvwxyz"
  awk '/^<review_input_contract>/{exit} {print}' "$tmp_dir/reviewer-a-input.md" >"$tmp_dir/reviewer-a-instructions.md"
  assert_file_contains "$tmp_dir/reviewer-a-instructions.md" '<simplify_output_contract>'
  assert_file_contains "$tmp_dir/reviewer-a-instructions.md" 'Your review_markdown must start with these headings in this order:'
  assert_file_contains "$tmp_dir/reviewer-a-instructions.md" '# Simplify Review'
  assert_file_contains "$tmp_dir/reviewer-a-instructions.md" '## Required'
  assert_file_contains "$tmp_dir/reviewer-a-instructions.md" '## Recommended'
  assert_file_contains "$tmp_dir/reviewer-a-instructions.md" '## Not needed'
  assert_file_contains "$artifact_dir/reviewer-results/reviewer-a/full/review.md" "# Simplify Review"
  local reviewer_a_output
  reviewer_a_output=$(cat "$tmp_dir/reviewer-a-output.txt")
  [[ "$reviewer_a_output" == "$canonical_artifact_dir/reviewer-results/reviewer-a/full/review.md" ]] ||
    fail "runner output mismatch: expected=$canonical_artifact_dir/reviewer-results/reviewer-a/full/review.md actual=$reviewer_a_output"

  MY_PR_CODEX_BIN="$fake_codex" \
    FAKE_ARGS="$tmp_dir/reviewer-c-args.txt" \
    FAKE_CAPTURE="$tmp_dir/reviewer-c-input.md" \
    /bin/bash "$runner_script" reviewer-c full 1 "$prompt_file" "$context_file" "$diff_file" \
    >"$tmp_dir/reviewer-c-output.txt"
  assert_file_contains "$tmp_dir/reviewer-c-args.txt" 'model="gpt-6.2-sol"'
  local diff_sha_prefix
  diff_sha_prefix=$({ sha256sum "$diff_file" 2>/dev/null || shasum -a 256 "$diff_file"; } | cut -c 1-12)
  grep -Eq "^MY_PR_END_RECEIPT reviewer=C chunk_id=full chunk_count=1 context_sha256_prefix=[a-f0-9]{12} diff_sha256_prefix=${diff_sha_prefix} end_nonce=[a-f0-9]{12} saw_context_end=true saw_diff_end=true\$" \
    "$tmp_dir/reviewer-c-input.md" || fail "end receipt does not carry 12-digit prefixes and nonce"
  assert_file_contains "$tmp_dir/reviewer-c-args.txt" 'model_reasoning_effort="medium"'
  awk '/^<review_input_contract>/{exit} {print}' "$tmp_dir/reviewer-c-input.md" >"$tmp_dir/reviewer-c-instructions.md"
  assert_file_not_contains "$tmp_dir/reviewer-c-instructions.md" '<simplify_output_contract>'

  if MY_PR_CODEX_BIN="$fake_codex" \
    MY_PR_CODEX_PROMPT_MAX_BYTES=100 \
    FAKE_ARGS="$tmp_dir/oversized-args.txt" \
    FAKE_CAPTURE="$tmp_dir/oversized-input.md" \
    /bin/bash "$runner_script" reviewer-c oversized 1 "$prompt_file" "$context_file" "$diff_file" \
    >"$tmp_dir/oversized-output.txt" 2>"$tmp_dir/oversized-error.txt"; then
    fail "oversized prompt unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/oversized-error.txt" "prompt exceeds byte limit"

  if MY_PR_CODEX_BIN="$fake_codex" \
    MY_PR_CODEX_PROMPT_MAX_BYTES=393217 \
    FAKE_ARGS="$tmp_dir/raised-cap-args.txt" \
    FAKE_CAPTURE="$tmp_dir/raised-cap-input.md" \
    /bin/bash "$runner_script" reviewer-c raised-cap 1 "$prompt_file" "$context_file" "$diff_file" \
    >"$tmp_dir/raised-cap-output.txt" 2>"$tmp_dir/raised-cap-error.txt"; then
    fail "raised prompt cap unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/raised-cap-error.txt" "1 through 393216"

  if MY_PR_CODEX_BIN="$fake_codex" \
    FAKE_BAD_RECEIPT=1 \
    FAKE_ARGS="$tmp_dir/bad-receipt-args.txt" \
    FAKE_CAPTURE="$tmp_dir/bad-receipt-input.md" \
    /bin/bash "$runner_script" reviewer-c bad-receipt 1 "$prompt_file" "$context_file" "$diff_file" \
    >"$tmp_dir/bad-receipt-output.txt" 2>"$tmp_dir/bad-receipt-error.txt"; then
    fail "bad receipt unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/bad-receipt-error.txt" "receipt or status is invalid"
  assert_file_contains "$tmp_dir/bad-receipt-error.txt" "field=diff_sha256_prefix expected=\"$diff_sha_prefix\" actual=\"000000000000\""
  assert_file_not_contains "$tmp_dir/bad-receipt-error.txt" "field=context_sha256_prefix"

  mkdir -p "$artifact_dir/reviewer-results/reviewer-c/stale"
  cp "$artifact_dir/reviewer-results/reviewer-c/full/result.json" \
    "$artifact_dir/reviewer-results/reviewer-c/stale/result.json"
  if MY_PR_CODEX_BIN="$fake_codex" \
    FAKE_NO_RESULT=1 \
    FAKE_ARGS="$tmp_dir/stale-args.txt" \
    FAKE_CAPTURE="$tmp_dir/stale-input.md" \
    /bin/bash "$runner_script" reviewer-c stale 1 "$prompt_file" "$context_file" "$diff_file" \
    >"$tmp_dir/stale-output.txt" 2>"$tmp_dir/stale-error.txt"; then
    fail "stale result unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/stale-error.txt" "result is missing or empty"

  if MY_PR_CODEX_BIN="$fake_codex" \
    FAKE_EXIT_CODE=7 \
    FAKE_ARGS="$tmp_dir/nonzero-args.txt" \
    FAKE_CAPTURE="$tmp_dir/nonzero-input.md" \
    /bin/bash "$runner_script" reviewer-c nonzero 1 "$prompt_file" "$context_file" "$diff_file" \
    >"$tmp_dir/nonzero-output.txt" 2>"$tmp_dir/nonzero-error.txt"; then
    fail "non-zero Codex exit unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/nonzero-error.txt" "Codex reviewer failed"

  if MY_PR_CODEX_BIN="$fake_codex" \
    FAKE_STATUS=REVIEW_INCOMPLETE \
    FAKE_ARGS="$tmp_dir/incomplete-args.txt" \
    FAKE_CAPTURE="$tmp_dir/incomplete-input.md" \
    /bin/bash "$runner_script" reviewer-c incomplete 1 "$prompt_file" "$context_file" "$diff_file" \
    >"$tmp_dir/incomplete-output.txt" 2>"$tmp_dir/incomplete-error.txt"; then
    fail "incomplete reviewer status unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/incomplete-error.txt" "receipt or status is invalid"
  assert_file_contains "$tmp_dir/incomplete-error.txt" 'field=status expected="COMPLETE" actual="REVIEW_INCOMPLETE"'

  if MY_PR_CODEX_BIN="$fake_codex" \
    FAKE_ARGS="$tmp_dir/missing-args.txt" \
    FAKE_CAPTURE="$tmp_dir/missing-input.md" \
    /bin/bash "$runner_script" reviewer-c missing 1 "$prompt_file" "$context_file.missing" "$diff_file" \
    >"$tmp_dir/missing-output.txt" 2>"$tmp_dir/missing-error.txt"; then
    fail "missing review input unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/missing-error.txt" "review input not found"

  : >"$artifact_dir/empty.md"
  if MY_PR_CODEX_BIN="$fake_codex" \
    FAKE_ARGS="$tmp_dir/empty-args.txt" \
    FAKE_CAPTURE="$tmp_dir/empty-input.md" \
    /bin/bash "$runner_script" reviewer-c empty 1 "$prompt_file" "$artifact_dir/empty.md" "$diff_file" \
    >"$tmp_dir/empty-output.txt" 2>"$tmp_dir/empty-error.txt"; then
    fail "empty review input unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/empty-error.txt" "not found or empty"

  if MY_PR_CODEX_BIN="$fake_codex" \
    FAKE_IGNORE_TAIL=1 \
    FAKE_ARGS="$tmp_dir/no-tail-args.txt" \
    FAKE_CAPTURE="$tmp_dir/no-tail-input.md" \
    /bin/bash "$runner_script" reviewer-c no-tail 1 "$prompt_file" "$context_file" "$diff_file" \
    >"$tmp_dir/no-tail-output.txt" 2>"$tmp_dir/no-tail-error.txt"; then
    fail "reviewer without end receipt unexpectedly succeeded"
  fi

  if MY_PR_CODEX_BIN="$fake_codex" \
    FAKE_SHORT_MARKDOWN=1 \
    FAKE_ARGS="$tmp_dir/short-markdown-args.txt" \
    FAKE_CAPTURE="$tmp_dir/short-markdown-input.md" \
    /bin/bash "$runner_script" reviewer-c short-markdown 1 "$prompt_file" "$context_file" "$diff_file" \
    >"$tmp_dir/short-markdown-output.txt" 2>"$tmp_dir/short-markdown-error.txt"; then
    fail "incomplete review Markdown unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/short-markdown-error.txt" "missing required section"
}

write_fake_claude() {
  local fake="$tmp_dir/fake-claude"
  cat >"$fake" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

: >"${FAKE_ARGS:?}"
for arg in "$@"; do
  if [[ -n "$arg" ]]; then
    printf '%s\n' "$arg" >>"$FAKE_ARGS"
  else
    printf '<EMPTY>\n' >>"$FAKE_ARGS"
  fi
done
printf '%s\n' "${CLAUDE_CODE_EFFORT_LEVEL:-}" >"${FAKE_EFFORT:?}"
pwd -P >"${FAKE_CWD:?}"
cat >"${FAKE_CAPTURE:?}"

if [[ -n "${FAKE_EXIT_CODE:-}" ]]; then
  exit "$FAKE_EXIT_CODE"
fi
if [[ "${FAKE_NO_RESULT:-0}" == "1" ]]; then
  jq -nc '{type:"system", subtype:"init"}'
  exit 0
fi

review_markdown='## PR understanding
- complete

## Findings
- none

<!-- END OF REVIEW -->'

jq -nc '{type:"system", subtype:"init"}'
jq -nc \
  --arg review_markdown "$review_markdown" \
  --argjson is_error "${FAKE_IS_ERROR:-false}" \
  --argjson permission_denials "${FAKE_PERMISSION_DENIALS:-[]}" \
  '{
    type: "result",
    subtype: "success",
    is_error: $is_error,
    permission_denials: $permission_denials,
    structured_output: {review_markdown: $review_markdown}
  }'
EOF
  chmod +x "$fake"
  printf '%s\n' "$fake"
}

test_reviewer_b_runner() {
  local artifact_dir="$tmp_dir/reviewer b artifacts"
  local prompt_file="$artifact_dir/reviewer-b-prompt.md"
  local context_file="$artifact_dir/pr-context.md"
  local diff_file="$artifact_dir/review.diff"
  local fake_claude
  local input_prompt
  local canonical_artifact_dir

  mkdir -p "$artifact_dir"
  canonical_artifact_dir=$(cd "$artifact_dir" && pwd -P)
  printf 'Review the embedded input and return the required Markdown.\n' >"$prompt_file"
  awk 'BEGIN { for (i = 1; i <= 30; i++) print "context line " i " 日本語" }' >"$context_file"
  awk 'BEGIN { for (i = 1; i <= 50; i++) print "+diff line " i }' >"$diff_file"

  input_prompt=$(
    /bin/bash "$reviewer_b_input_builder" full 1 "$prompt_file" "$context_file" "$diff_file"
  )
  [[ "$input_prompt" == "$canonical_artifact_dir/reviewer-results/reviewer-b/full/input.md" ]] ||
    fail "Reviewer B input path mismatch: $input_prompt"
  assert_file_contains "$input_prompt" "context line 30 日本語"
  assert_file_contains "$input_prompt" "+diff line 50"
  assert_file_contains "$input_prompt" "MY_PR_END_RECEIPT reviewer=B chunk_id=full chunk_count=1"
  assert_file_contains "$input_prompt" "No tools are available."

  if MY_PR_CLAUDE_PROMPT_MAX_BYTES=100 \
    /bin/bash "$reviewer_b_input_builder" oversized 1 "$prompt_file" "$context_file" "$diff_file" \
    >"$tmp_dir/reviewer-b-oversized-output.txt" 2>"$tmp_dir/reviewer-b-oversized-error.txt"; then
    fail "oversized Reviewer B prompt unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/reviewer-b-oversized-error.txt" "Claude review prompt exceeds byte limit"

  fake_claude=$(write_fake_claude)
  MY_PR_CLAUDE_BIN="$fake_claude" \
    FAKE_ARGS="$tmp_dir/claude-args.txt" \
    FAKE_EFFORT="$tmp_dir/claude-effort.txt" \
    FAKE_CWD="$tmp_dir/claude-cwd.txt" \
    FAKE_CAPTURE="$tmp_dir/claude-input.md" \
    /bin/bash "$reviewer_b_runner" full 1 "$prompt_file" "$context_file" "$diff_file" \
    >"$tmp_dir/claude-output.txt"

  assert_file_contains "$tmp_dir/claude-args.txt" "--model"
  assert_file_contains "$tmp_dir/claude-args.txt" "opus"
  assert_file_contains "$tmp_dir/claude-args.txt" "--effort"
  assert_file_contains "$tmp_dir/claude-args.txt" "high"
  assert_file_contains "$tmp_dir/claude-args.txt" "--tools"
  assert_file_contains "$tmp_dir/claude-args.txt" "<EMPTY>"
  assert_file_contains "$tmp_dir/claude-args.txt" "--safe-mode"
  assert_file_contains "$tmp_dir/claude-args.txt" "--strict-mcp-config"
  assert_file_contains "$tmp_dir/claude-args.txt" "--no-session-persistence"
  [[ "$(cat "$tmp_dir/claude-effort.txt")" == "high" ]] || fail "Claude effort environment was not fixed to high"
  [[ "$(cat "$tmp_dir/claude-cwd.txt")" == "$canonical_artifact_dir/reviewer-results/reviewer-b/full/claude-cwd" ]] ||
    fail "Claude did not run from the isolated artifact directory"
  assert_file_contains "$tmp_dir/claude-input.md" "context line 30 日本語"
  assert_file_contains "$tmp_dir/claude-input.md" "+diff line 50"
  assert_file_contains "$artifact_dir/reviewer-results/reviewer-b/full/review.md" "## PR understanding"
  [[ "$(cat "$tmp_dir/claude-output.txt")" == "$canonical_artifact_dir/reviewer-results/reviewer-b/full/review.md" ]] ||
    fail "Reviewer B runner output path mismatch"

  if MY_PR_CLAUDE_BIN="$fake_claude" \
    FAKE_ARGS="$tmp_dir/claude-denied-args.txt" \
    FAKE_EFFORT="$tmp_dir/claude-denied-effort.txt" \
    FAKE_CWD="$tmp_dir/claude-denied-cwd.txt" \
    FAKE_CAPTURE="$tmp_dir/claude-denied-input.md" \
    FAKE_PERMISSION_DENIALS='["Read"]' \
    /bin/bash "$reviewer_b_runner" denied 1 "$prompt_file" "$context_file" "$diff_file" \
    >"$tmp_dir/claude-denied-output.txt" 2>"$tmp_dir/claude-denied-error.txt"; then
    fail "permission-denied Reviewer B unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/claude-denied-error.txt" "missing, incomplete, or denied"

}

test_reviewer_b_validator() {
  local valid="$tmp_dir/reviewer-b-valid.md"
  local summary="$tmp_dir/reviewer-b-summary.md"
  local truncated="$tmp_dir/reviewer-b-truncated.md"

  cat >"$valid" <<'EOF'
## PR understanding
- Description: test

## Findings
- none

<!-- END OF REVIEW -->
EOF
  printf '%s\n' 'Reviewer B completed the review and found no blocking issues.' >"$summary"

  /bin/bash "$reviewer_b_validator" "$valid"
  if /bin/bash "$reviewer_b_validator" "$summary" \
    >"$tmp_dir/reviewer-b-summary-output.txt" 2>"$tmp_dir/reviewer-b-summary-error.txt"; then
    fail "Reviewer B summary unexpectedly passed validation"
  fi
  assert_file_contains "$tmp_dir/reviewer-b-summary-error.txt" "missing required section"

  head -n 5 "$valid" >"$truncated"
  printf '%s\n' '1. **app.py:3** — truncated' '   - Severity: high' >>"$truncated"
  if /bin/bash "$reviewer_b_validator" "$truncated" \
    >"$tmp_dir/reviewer-b-truncated-output.txt" 2>"$tmp_dir/reviewer-b-truncated-error.txt"; then
    fail "truncated Reviewer B output unexpectedly passed validation"
  fi
  assert_file_contains "$tmp_dir/reviewer-b-truncated-error.txt" "required terminal line"
}

test_review_prompts() {
  local test_repo="$tmp_dir/prompt repo"
  local artifact_env
  local artifact_dir
  local output
  local simplify_prompt
  local correctness_prompt
  local prompt
  local focus_file="$tmp_dir/review-focus.md"

  mkdir -p "$test_repo"
  git -C "$test_repo" init -q -b feat/prompt-test
  git -C "$test_repo" config user.name "Test User"
  git -C "$test_repo" config user.email "test@example.com"
  printf 'base\n' >"$test_repo/base.txt"
  git -C "$test_repo" add base.txt
  git -C "$test_repo" commit -qm "chore: add base"
  printf 'changed\n' >"$test_repo/変更.txt"
  git -C "$test_repo" add 変更.txt
  git -C "$test_repo" commit -qm "feat: change"

  artifact_env=$(cd "$test_repo" && /bin/bash "$prepare_script" HEAD~1 2>/dev/null)
  artifact_dir=$(dirname "$artifact_env")
  output=$(cd "$test_repo" && /bin/bash "$prompts_script" "$artifact_env")
  simplify_prompt=$(printf '%s\n' "$output" | awk -F '\t' '$1 == "simplify" { print $2 }')
  correctness_prompt=$(printf '%s\n' "$output" | awk -F '\t' '$1 == "correctness" { print $2 }')
  [[ "$simplify_prompt" == "$artifact_dir/simplify-review-prompt.md" ]] ||
    fail "simplify prompt path mismatch: $simplify_prompt"
  [[ "$correctness_prompt" == "$artifact_dir/correctness-review-prompt.md" ]] ||
    fail "correctness prompt path mismatch: $correctness_prompt"

  for prompt in "$simplify_prompt" "$correctness_prompt"; do
    assert_file_contains "$prompt" "Branch: feat/prompt-test"
    assert_file_contains "$prompt" "Base ref: HEAD~1"
    assert_file_contains "$prompt" "変更.txt"
    assert_file_not_contains "$prompt" "{{"
    assert_file_not_contains "$prompt" "<additional_focus>"
  done
  assert_file_contains "$correctness_prompt" "## Findings"
  assert_file_not_contains "$correctness_prompt" "Ready to merge"
  (
    # shellcheck source=/dev/null
    source "$artifact_env"
    [[ "$MY_PR_CORRECTNESS_PROMPT" == "$correctness_prompt" ]] || fail "correctness prompt path was not persisted"
    [[ "$MY_PR_SIMPLIFY_PROMPT" == "$simplify_prompt" ]] || fail "simplify prompt path was not persisted"
  )

  printf 'Check Japanese prose for unclear actors.\n' >"$focus_file"
  (cd "$test_repo" && /bin/bash "$prompts_script" "$artifact_env" "$focus_file" >/dev/null)
  for prompt in "$simplify_prompt" "$correctness_prompt"; do
    assert_file_contains "$prompt" "<additional_focus>"
    assert_file_contains "$prompt" "Check Japanese prose for unclear actors."
  done

  mkdir -p "$tmp_dir/other repo"
  git -C "$tmp_dir/other repo" init -q
  if (cd "$tmp_dir/other repo" && /bin/bash "$prompts_script" "$artifact_env") \
    >"$tmp_dir/other-repo-output.txt" 2>"$tmp_dir/other-repo-error.txt"; then
    fail "prompt generation from another repository unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/other-repo-error.txt" "artifact dir is outside the current repository"

  : >"$focus_file"
  if (cd "$test_repo" && /bin/bash "$prompts_script" "$artifact_env" "$focus_file") \
    >"$tmp_dir/empty-focus-output.txt" 2>"$tmp_dir/empty-focus-error.txt"; then
    fail "empty additional focus file unexpectedly succeeded"
  fi
  assert_file_contains "$tmp_dir/empty-focus-error.txt" "additional focus file not found or empty"
}

test_reviewer_b_schema() {
  jq -e '
    has("$schema") | not
  ' "$reviewer_b_schema" >/dev/null ||
    fail "Reviewer B schema must not declare a dialect unsupported by Claude CLI"

  jq -e '
    .type == "object" and
    .additionalProperties == false and
    .required == ["review_markdown"] and
    .properties.review_markdown.type == "string"
  ' "$reviewer_b_schema" >/dev/null ||
    fail "Reviewer B schema does not require review_markdown"
}

test_documented_state_contract() {
  if grep -R -n -- 'MY_PR_SKILL_DIR' "$skill_root" >"$tmp_dir/legacy-skill-dir.txt"; then
    cat "$tmp_dir/legacy-skill-dir.txt" >&2
    fail "my-pr still depends on MY_PR_SKILL_DIR"
  fi
  if grep -R -n -- 'eval "$(bash' "$skill_root" >"$tmp_dir/legacy-eval.txt"; then
    cat "$tmp_dir/legacy-eval.txt" >&2
    fail "my-pr still documents cross-shell eval state"
  fi
}

test_reviewer_model_configuration() {
  jq -e '
    .model == "opus" and
    .effortLevel == "high" and
    .modelSettings."claude-opus-5-5".effortLevel == "high" and
    (.env | has("CLAUDE_CODE_EFFORT_LEVEL") | not)
  ' "$claude_settings" >/dev/null ||
    fail "Claude settings must use Opus 5.5 at high effort without a global effort environment variable"

  assert_file_contains "$reviewer_b_agent" 'name: my-pr-reviewer'
  assert_file_contains "$reviewer_b_agent" 'tools: []'
  assert_file_contains "$reviewer_b_agent" 'model: opus'
  assert_file_contains "$reviewer_b_agent" 'effort: high'
  assert_file_contains "$reviewer_b_agent" 'background: true'
}

test_chunking
test_runner
test_reviewer_b_runner
test_reviewer_b_validator
test_review_prompts
test_reviewer_b_schema
test_documented_state_contract
test_reviewer_model_configuration
echo "PASS: my-pr review input tests"
