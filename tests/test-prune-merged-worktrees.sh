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
orca_workspaces="$tmp_dir/orca/workspaces"
fake_bin="$tmp_dir/bin"
fixtures="$tmp_dir/fixtures"
orca_rm_log="$tmp_dir/orca-rm.log"
# Far enough ahead that git metadata written by this test counts as idle.
now_epoch=$(($(date +%s) + 10 * 24 * 60 * 60))

mkdir -p "$fake_bin" "$fixtures/gh" "$worktrees" "$orca_workspaces/app"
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
for name in orca-pinned orca-live orca-unverifiable orca-recent orca-removable process-cwd excluded-bench outer; do
  git -C "$main_repo" worktree add -qb "$name" "$worktrees/$name" staging
done
# A dirty worktree nested inside a removable one keeps its parent.
git -C "$main_repo" worktree add -qb inner "$worktrees/outer/.tmp/inner" staging
printf 'scratch\n' >"$worktrees/outer/.tmp/inner/scratch.txt"
# A registered worktree whose .git file no longer points at git metadata.
git -C "$main_repo" worktree add -qb broken-checkout "$worktrees/broken-checkout" staging
printf 'gitdir: %s\n' "$tmp_dir/missing" >"$worktrees/broken-checkout/.git"

orca_entry() {
  local name=$1 pinned=$2 live=$3 activity_ms=$4 unverifiable=${5:-0}
  printf '{"path":"%s","isPinned":%s,"liveTerminalCount":%s,"unverifiableTerminalCount":%s,"lastActivityAt":%s}' \
    "$worktrees/$name" "$pinned" "$live" "$unverifiable" "$activity_ms"
}
cat >"$fixtures/orca-ps.json" <<JSON
{"ok":true,"result":{"worktrees":[
  $(orca_entry orca-pinned true 0 0),
  $(orca_entry orca-live false 1 0),
  $(orca_entry orca-unverifiable false 0 0 1),
  $(orca_entry orca-recent false 0 $((now_epoch * 1000))),
  $(orca_entry orca-removable false 0 0)
]}}
JSON
cat >"$fixtures/orca-ps-truncated.json" <<JSON
{"ok":true,"result":{"truncated":true,"totalCount":20,"worktrees":[
  $(orca_entry orca-pinned true 0 0)
]}}
JSON
cat >"$fixtures/orca-ps-invalid.json" <<'JSON'
{"ok":true,"result":{"worktrees":[{"isPinned":false,"liveTerminalCount":0}]}}
JSON
cat >"$fixtures/orca-unavailable.json" <<'JSON'
{"id":"local","ok":false,"error":{"code":"runtime_unavailable","message":"Could not read Orca runtime metadata at /tmp/orca-runtime.json."}}
JSON
cat >"$fixtures/orca-status-stopped.json" <<'JSON'
{"id":"local-status","ok":true,"result":{"app":{"running":false,"pid":null},"runtime":{"state":"not_running","reachable":false}}}
JSON
cat >"$fixtures/orca-status-running.json" <<'JSON'
{"id":"local-status","ok":true,"result":{"app":{"running":true,"pid":12345},"runtime":{"state":"restarting","reachable":false}}}
JSON

cat >"$fake_bin/gh" <<SH
#!/usr/bin/env bash
[[ -z "\${FAKE_GH_FAIL:-}" ]] || { echo 'gh: network down' >&2; exit 1; }
[[ "\$*" == *"-R example/app"* ]] || { echo "unexpected gh args: \$*" >&2; exit 2; }
state="all"
while [[ \$# -gt 0 ]]; do
  case "\$1" in
    --head) branch=\$2; shift 2 ;;
    --state) state=\$2; shift 2 ;;
    *) shift ;;
  esac
done
if [[ "\$state" == "open" && -f "$fixtures/gh/\$branch.open.json" ]]; then
  cat "$fixtures/gh/\$branch.open.json"
  exit 0
fi
cat "$fixtures/gh/\$branch.json" 2>/dev/null || echo '[]'
SH
cat >"$fake_bin/orca" <<SH
#!/usr/bin/env bash
case "\$1 \${2:-}" in
  "status "*)
    case "\${FAKE_ORCA_MODE:-ok}" in
      stopped|stop-before-apply) cat "$fixtures/orca-status-stopped.json" ;;
      running-unavailable) cat "$fixtures/orca-status-running.json" ;;
      *) cat "$fixtures/orca-status-running.json" ;;
    esac
    ;;
  "worktree ps")
    [[ "\$*" == *"--environment local"* ]] || { echo "missing --environment local: \$*" >&2; exit 2; }
    [[ "\$*" == *"--limit 10000"* ]] || { echo "missing --limit 10000: \$*" >&2; exit 2; }
    case "\${FAKE_ORCA_MODE:-ok}" in
      stopped|running-unavailable)
        cat "$fixtures/orca-unavailable.json"
        exit 1
        ;;
      truncated)
        cat "$fixtures/orca-ps-truncated.json"
        ;;
      invalid-entry)
        cat "$fixtures/orca-ps-invalid.json"
        ;;
      stop-before-apply)
        count_file="$tmp_dir/orca-ps-calls"
        calls=\$(cat "\$count_file" 2>/dev/null || echo 0)
        calls=\$((calls + 1))
        printf '%s' "\$calls" >"\$count_file"
        if [[ "\$calls" -ge 2 ]]; then
          cat "$fixtures/orca-unavailable.json"
          exit 1
        fi
        cat "$fixtures/orca-ps-stop-race.json"
        ;;
      mutate-before-apply)
        count_file="$tmp_dir/orca-ps-mutate-calls"
        calls=\$(cat "\$count_file" 2>/dev/null || echo 0)
        calls=\$((calls + 1))
        printf '%s' "\$calls" >"\$count_file"
        if [[ "\$calls" -ge 2 ]]; then
          if [[ -n "\${FAKE_MUTATE_COMMIT_DIR:-}" ]]; then
            printf 'late-work\n' >"\$FAKE_MUTATE_COMMIT_DIR/late.txt"
            git -C "\$FAKE_MUTATE_COMMIT_DIR" add late.txt
            git -C "\$FAKE_MUTATE_COMMIT_DIR" commit -qm late
          fi
          cat "$fixtures/orca-ps-mutate-second.json"
        else
          cat "$fixtures/orca-ps-mutate-first.json"
        fi
        ;;
      *)
        cat "$fixtures/orca-ps.json"
        ;;
    esac
    ;;
  "worktree rm")
    [[ "\$*" == *"--environment local"* ]] || { echo "missing --environment local: \$*" >&2; exit 2; }
    path=""
    while [[ \$# -gt 0 ]]; do
      if [[ "\$1" == "--worktree" ]]; then
        path=\${2#path:}
        shift 2
        continue
      fi
      shift
    done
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
    --orca-workspaces-dir "$orca_workspaces" \
    --now-epoch "$now_epoch" \
    --verbose "$@"
}

removed=(merged-into-default squash-merged detached-landed orca-removable)
kept=(pr-open ahead-of-pr untracked-file orca-pinned orca-live orca-unverifiable orca-recent process-cwd excluded-bench outer outer/.tmp/inner broken-checkout)

# A failed lookup must stop the run before anything is removed.
if FAKE_GH_FAIL=1 run_prune --apply >"$tmp_dir/failed.out" 2>&1; then
  echo 'expected a gh failure to fail the run' >&2
  exit 1
fi
grep -q 'network down' "$tmp_dir/failed.out" || {
  cat "$tmp_dir/failed.out" >&2
  exit 1
}

# A truncated Orca worktree listing must abort before anything is removed.
if FAKE_ORCA_MODE=truncated run_prune --apply >"$tmp_dir/truncated.out" 2>&1; then
  echo 'expected a truncated orca worktree ps response to fail the run' >&2
  exit 1
fi
grep -q 'truncated' "$tmp_dir/truncated.out" || {
  cat "$tmp_dir/truncated.out" >&2
  exit 1
}

# An invalid Orca entry missing required fields must abort before anything is removed.
if FAKE_ORCA_MODE=invalid-entry run_prune --apply >"$tmp_dir/invalid.out" 2>&1; then
  echo 'expected an invalid orca worktree ps entry to fail the run' >&2
  exit 1
fi
grep -q 'missing a valid path' "$tmp_dir/invalid.out" || {
  cat "$tmp_dir/invalid.out" >&2
  exit 1
}

# A runtime_unavailable error while Orca is still running/restarting must fail
# with the JSON error details instead of silently skipping protection.
if FAKE_ORCA_MODE=running-unavailable run_prune --apply >"$tmp_dir/orca-err.out" 2>&1; then
  echo 'expected runtime_unavailable while Orca is running to fail' >&2
  exit 1
fi
grep -q 'runtime_unavailable: Could not read Orca runtime metadata' "$tmp_dir/orca-err.out" || {
  cat "$tmp_dir/orca-err.out" >&2
  exit 1
}

for name in "${removed[@]}" "${kept[@]}"; do
  [[ -d "$worktrees/$name" ]] || {
    echo "removed $name despite a failed lookup" >&2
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
grep -qx 'DRY-RUN candidates=4 inspected=16' "$tmp_dir/dry-run.out" || {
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
expect_reason 'KEEP orca-unverifiable-terminal' orca-unverifiable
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

# When Orca is stopped, protect worktrees under --orca-workspaces-dir while
# still pruning ordinary merged worktrees elsewhere.
git -C "$main_repo" worktree add -qb orca-stopped-protected "$orca_workspaces/app/orca-stopped-protected" staging
git -C "$main_repo" worktree add -qb ordinary-while-orca-stopped "$worktrees/ordinary-while-orca-stopped" staging

FAKE_ORCA_MODE=stopped run_prune --apply >"$tmp_dir/orca-stopped.out"
grep -qx "SKIP orca-not-running protecting $orca_workspaces" "$tmp_dir/orca-stopped.out" || {
  cat "$tmp_dir/orca-stopped.out" >&2
  exit 1
}
grep -qx "KEEP orca-not-running $orca_workspaces/app/orca-stopped-protected" "$tmp_dir/orca-stopped.out" || {
  cat "$tmp_dir/orca-stopped.out" >&2
  exit 1
}
grep -qx "REMOVED in-origin/staging $worktrees/ordinary-while-orca-stopped" "$tmp_dir/orca-stopped.out" || {
  cat "$tmp_dir/orca-stopped.out" >&2
  exit 1
}
[[ -d "$orca_workspaces/app/orca-stopped-protected" ]] || {
  echo 'removed worktree under --orca-workspaces-dir while Orca was stopped' >&2
  exit 1
}
[[ ! -e "$worktrees/ordinary-while-orca-stopped" ]] || {
  echo 'did not remove ordinary worktree while Orca was stopped' >&2
  exit 1
}

# If Orca stops between initial discovery and --apply removal, protect Orca
# workspace candidates on the pre-removal re-check, including Orca-managed
# worktrees outside --orca-workspaces-dir.
git -C "$main_repo" worktree add -qb orca-external-race "$worktrees/orca-external-race" staging
cat >"$fixtures/orca-ps-stop-race.json" <<JSON
{"ok":true,"result":{"worktrees":[
  {"path":"$orca_workspaces/app/orca-stopped-protected","isPinned":false,"liveTerminalCount":0,"unverifiableTerminalCount":0,"lastActivityAt":0},
  {"path":"$worktrees/orca-external-race","isPinned":false,"liveTerminalCount":0,"unverifiableTerminalCount":0,"lastActivityAt":0}
]}}
JSON
FAKE_ORCA_MODE=stop-before-apply run_prune --apply >"$tmp_dir/orca-stop-race.out"
grep -qx "KEEP-UPDATED orca-not-running $orca_workspaces/app/orca-stopped-protected" "$tmp_dir/orca-stop-race.out" || {
  cat "$tmp_dir/orca-stop-race.out" >&2
  exit 1
}
grep -qx "KEEP-UPDATED orca-not-running $worktrees/orca-external-race" "$tmp_dir/orca-stop-race.out" || {
  cat "$tmp_dir/orca-stop-race.out" >&2
  exit 1
}
[[ -d "$orca_workspaces/app/orca-stopped-protected" ]] || {
  echo 'removed Orca worktree after Orca stopped mid-run' >&2
  exit 1
}
[[ -d "$worktrees/orca-external-race" ]] || {
  echo 'removed external Orca worktree after Orca stopped mid-run' >&2
  exit 1
}

# Regression tests for pre-delete re-checks and registration safety:
# 1) A child kept at apply time must keep its parent candidate too.
# 2) A candidate whose HEAD changes after initial scan must not be removed.
# 3) A nested worktree whose .git file was deleted must stay broken-checkout.
# 4) A prunable worktree entry must not be pruned wholesale by apply.
# 5) An open PR beyond the 50-PR history page must still protect its branch.
git -C "$main_repo" worktree add -qb race-parent "$worktrees/race-parent" staging
git -C "$main_repo" worktree add -qb race-child "$worktrees/race-parent/.tmp/race-child" staging
git -C "$main_repo" worktree add -q --detach "$worktrees/race-head-changed" staging
git -C "$main_repo" worktree add -qb nested-missing-dotgit "$worktrees/outer/.tmp/nested-missing-dotgit" staging
rm "$worktrees/outer/.tmp/nested-missing-dotgit/.git"
git -C "$main_repo" worktree add -qb nested-parent-gitdir "$worktrees/outer/.tmp/nested-parent-gitdir" staging
printf 'gitdir: %s\n' "$main_repo/.git" >"$worktrees/outer/.tmp/nested-parent-gitdir/.git"
git -C "$main_repo" worktree add -qb prunable-kept "$worktrees/prunable-kept" staging
rm -rf "$worktrees/prunable-kept"
git -C "$main_repo" worktree add -qb many-prs "$worktrees/many-prs" staging
python3 - <<PY >"$fixtures/gh/many-prs.json"
import json
print(json.dumps([{"number": i, "state": "CLOSED", "headRefOid": "0" * 40} for i in range(1, 51)]))
PY
printf '[{"number":999}]\n' >"$fixtures/gh/many-prs.open.json"

cat >"$fixtures/orca-ps-mutate-first.json" <<JSON
{"ok":true,"result":{"worktrees":[
  {"path":"$worktrees/race-parent/.tmp/race-child","isPinned":false,"liveTerminalCount":0,"unverifiableTerminalCount":0,"lastActivityAt":0}
]}}
JSON
cat >"$fixtures/orca-ps-mutate-second.json" <<JSON
{"ok":true,"result":{"worktrees":[
  {"path":"$worktrees/race-parent/.tmp/race-child","isPinned":true,"liveTerminalCount":0,"unverifiableTerminalCount":0,"lastActivityAt":0}
]}}
JSON
FAKE_ORCA_MODE=mutate-before-apply FAKE_MUTATE_COMMIT_DIR="$worktrees/race-head-changed" \
  run_prune --apply >"$tmp_dir/mutate.out"
grep -qx "KEEP-UPDATED orca-pinned $worktrees/race-parent/.tmp/race-child" "$tmp_dir/mutate.out" || {
  cat "$tmp_dir/mutate.out" >&2
  exit 1
}
grep -qx "KEEP-UPDATED contains-kept-worktree $worktrees/race-parent" "$tmp_dir/mutate.out" || {
  cat "$tmp_dir/mutate.out" >&2
  exit 1
}
grep -qx "KEEP-UPDATED changed-since-scan $worktrees/race-head-changed" "$tmp_dir/mutate.out" || {
  cat "$tmp_dir/mutate.out" >&2
  exit 1
}
grep -Ex "KEEP (broken-checkout|prunable) $worktrees/outer/\.tmp/nested-missing-dotgit" "$tmp_dir/mutate.out" || {
  cat "$tmp_dir/mutate.out" >&2
  exit 1
}
grep -qx "KEEP broken-checkout $worktrees/outer/.tmp/nested-parent-gitdir" "$tmp_dir/mutate.out" || {
  cat "$tmp_dir/mutate.out" >&2
  exit 1
}
grep -qx "KEEP not-landed $worktrees/many-prs" "$tmp_dir/mutate.out" || {
  cat "$tmp_dir/mutate.out" >&2
  exit 1
}
[[ -d "$worktrees/race-parent/.tmp/race-child" && -d "$worktrees/race-parent" ]] || {
  echo 'removed parent or child worktree after child became pinned' >&2
  exit 1
}
[[ -d "$worktrees/race-head-changed" ]] || {
  echo 'removed worktree whose HEAD changed mid-run' >&2
  exit 1
}
[[ -d "$worktrees/outer/.tmp/nested-missing-dotgit" ]] || {
  echo 'removed nested worktree whose .git file was missing' >&2
  exit 1
}
[[ -d "$worktrees/outer/.tmp/nested-parent-gitdir" ]] || {
  echo 'removed nested worktree whose .git file pointed at the parent repo' >&2
  exit 1
}
[[ -d "$worktrees/many-prs" ]] || {
  echo 'removed worktree with open PR past the 50-PR limit' >&2
  exit 1
}
git -C "$main_repo" worktree list --porcelain | grep -Fq "worktree $worktrees/prunable-kept" || {
  echo 'apply pruned a kept prunable worktree registration' >&2
  exit 1
}

printf 'test-prune-merged-worktrees: OK\n'
