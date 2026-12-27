#!/usr/bin/env bash

set -euo pipefail

repo_root=$(git rev-parse --show-toplevel)
prune_script="$repo_root/home/dot_local/bin/executable_prune-old-worktrees"
tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/prune-old-worktrees-test.XXXXXX")
server_pid=""
process_pid=""
cleanup() {
  for pid in "$server_pid" "$process_pid"; do
    if [[ -n "$pid" ]]; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

ghq_root="$tmp_dir/ghq"
main_repo="$ghq_root/github.com/example/app"
worktree_base="${main_repo}-worktree"
now_epoch=2000000000
old_epoch=$((now_epoch - 40 * 24 * 60 * 60))
recent_epoch=$((now_epoch - 5 * 24 * 60 * 60))
old_timestamp=$(date -u -d "@$old_epoch" +%Y-%m-%dT%H:%M:%SZ)
recent_timestamp=$(date -u -d "@$recent_epoch" +%Y-%m-%dT%H:%M:%SZ)

mkdir -p "$main_repo" "$worktree_base"
git -C "$main_repo" init -q -b main
git -C "$main_repo" config user.email test@example.com
git -C "$main_repo" config user.name Test
printf 'base\n' >"$main_repo/README.md"
printf '.env\n' >"$main_repo/.gitignore"
git -C "$main_repo" add README.md .gitignore
git -C "$main_repo" commit -qm initial
git -C "$main_repo" update-ref refs/remotes/origin/main HEAD
git -C "$main_repo" update-ref refs/remotes/origin/staging HEAD

for name in old old-unmerged old-upstream old-base-fallback race recent-file \
  recent-session invalid missing claude mixed dirty untracked unreadable running process locked; do
  git -C "$main_repo" worktree add -qb "$name" "$worktree_base/$name"
done
git -C "$main_repo" worktree add -qb release/old "$worktree_base/protected"
git -C "$main_repo" worktree add -q --detach "$worktree_base/detached-reachable" main
git -C "$main_repo" worktree add -q --detach "$worktree_base/detached-unique" main
git -C "$main_repo" worktree add -q --detach "$worktree_base/detached-tagged" main
git -C "$worktree_base/detached-unique" commit --allow-empty -qm unique
git -C "$worktree_base/detached-tagged" commit --allow-empty -qm tagged
git -C "$worktree_base/detached-tagged" tag keep-commit

for name in old-unmerged old-upstream old-base-fallback; do
  git -C "$worktree_base/$name" commit --allow-empty -qm "$name"
done
git -C "$main_repo" branch upstream-target old-upstream
git -C "$main_repo" config branch.old-upstream.remote .
git -C "$main_repo" config branch.old-upstream.merge refs/heads/upstream-target
git -C "$main_repo" config branch.old-base-fallback.remote .
git -C "$main_repo" config branch.old-base-fallback.merge refs/heads/old-unmerged
git -C "$main_repo" update-ref refs/remotes/origin/staging refs/heads/old-base-fallback
# staging has priority over main as a fallback target.
git -C "$main_repo" update-ref refs/remotes/origin/main refs/heads/old-unmerged

printf 'edited\n' >"$worktree_base/dirty/README.md"
printf 'untracked\n' >"$worktree_base/untracked/local.txt"
printf 'ignored\n' >"$worktree_base/old/.env"
mv "$worktree_base/unreadable/.git" "$tmp_dir/bad-worktree-gitfile"
git -C "$main_repo" worktree lock "$worktree_base/locked"
touch -d "@$old_epoch" "$worktree_base"/*/{README.md,.gitignore} \
  "$worktree_base/untracked/local.txt" "$worktree_base/old/.env"
touch -d "@$recent_epoch" "$worktree_base/recent-file/README.md"
(cd "$worktree_base/process" && exec sleep 120) &
process_pid=$!
for _ in {1..50}; do
  [[ $(readlink "/proc/$process_pid/cwd") == "$worktree_base/process" ]] && break
  sleep 0.1
done
[[ $(readlink "/proc/$process_pid/cwd") == "$worktree_base/process" ]]

printf 'disabled\n' >"$tmp_dir/mode"
printf '0\n' >"$tmp_dir/requests"
python3 - "$tmp_dir" "$main_repo" "$old_timestamp" "$recent_timestamp" <<'PY' &
import http.server
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
repo = sys.argv[2]
old, recent = sys.argv[3:5]

def project(path, name, timestamp=old):
    return {
        "id": name,
        "lastModifiedAt": timestamp,
        "source": {"kind": "provider-virtual"},
        "meta": {"isWorktree": True, "projectPath": str(path), "mainRepoPath": repo},
    }

paths = sorted(Path(f"{repo}-worktree").iterdir())

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def do_GET(self):
        mode = (root / "mode").read_text().strip()
        if self.path == "/api/worktree-cleanup/config":
            data = {"config": {"enabled": mode != "disabled", "retentionDays": 30,
                               "deleteBranchMode": "keep" if mode == "keep" else "merged"}}
        elif self.path == "/api/agents/session-processes":
            data = {"processes": [{"projectId": "running", "status": "waiting", "cwd": None}]}
        elif self.path == "/api/projects":
            requests = root / "requests"
            count = int(requests.read_text()) + 1
            requests.write_text(str(count))
            if mode == "fail" or (mode == "fail-recheck" and count == 2):
                self.send_error(503)
                return
            if mode == "malformed":
                data = {"projects": None}
            else:
                projects = []
                for path in paths:
                    name = path.name
                    item = project(path, name)
                    if name == "invalid":
                        item["lastModifiedAt"] = "invalid"
                    if name == "missing":
                        item.pop("lastModifiedAt")
                    if name == "claude":
                        item.pop("source")
                    if name == "mixed":
                        projects.append({**item, "id": "claude-alias", "source": None})
                    if name == "race" and mode == "apply" and count == 2:
                        item["lastModifiedAt"] = recent
                    if name == "recent-session":
                        projects.append(project(path, "recent-alias", recent))
                    if mode != "keep" or name == "race":
                        projects.append(item)
                data = {"projects": projects}
        else:
            self.send_error(404)
            return
        body = json.dumps(data).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
(root / "port").write_text(str(server.server_port))
server.serve_forever()
PY
server_pid=$!
for _ in {1..50}; do
  [[ -s "$tmp_dir/port" ]] && break
  sleep 0.1
done
[[ -s "$tmp_dir/port" ]]
run_prune() {
  python3 "$prune_script" --ghq-root "$ghq_root" \
    --ccv-origin "http://127.0.0.1:$(<"$tmp_dir/port")" --now-epoch "$now_epoch" "$@"
}

grep -Fxq 'DISABLED worktree cleanup is disabled in CCV' <<<"$(run_prune --apply)"
[[ $(<"$tmp_dir/requests") == 0 ]]

printf 'dry\n' >"$tmp_dir/mode"
dry_run=$(run_prune)
[[ $(<"$tmp_dir/requests") == 1 ]]
for name in old old-unmerged old-upstream old-base-fallback race detached-reachable detached-tagged protected; do
  grep -Fxq "CANDIDATE $worktree_base/$name" <<<"$dry_run"
  [[ -d "$worktree_base/$name" ]]
done
for check in 'active-session running' 'active-process process' 'uncommitted-changes dirty' \
  'uncommitted-changes untracked' 'unreferenced-detached-head detached-unique' \
  'git-unreadable unreadable' 'invalid-session-time invalid' 'invalid-session-time missing' \
  'unverified-session-time claude' 'unverified-session-time mixed' 'locked-worktree locked' \
  'recent-file recent-file' 'recent-session recent-session'; do
  read -r reason name <<<"$check"
  grep -Fxq "KEEP $reason $worktree_base/$name" <<<"$dry_run"
done
grep -Fxq 'DRY-RUN candidates=8 inspected=21' <<<"$dry_run"

for mode in fail malformed fail-recheck; do
  printf '%s\n' "$mode" >"$tmp_dir/mode"
  printf '0\n' >"$tmp_dir/requests"
  if run_prune --apply >"$tmp_dir/out" 2>"$tmp_dir/err"; then
    echo "project list $mode should fail" >&2
    exit 1
  fi
  grep -Fq '/api/projects' "$tmp_dir/err"
  [[ -d "$worktree_base/old" ]]
  [[ -d "$worktree_base/race" ]]
done

printf 'apply\n' >"$tmp_dir/mode"
printf '0\n' >"$tmp_dir/requests"
apply_output=$(run_prune --apply)
[[ $(<"$tmp_dir/requests") == 2 ]]
grep -Fxq "KEEP-UPDATED session-list-changed $worktree_base/race" <<<"$apply_output"
grep -Fxq 'APPLIED removed=7 inspected=21' <<<"$apply_output"
for name in old old-unmerged old-upstream old-base-fallback detached-reachable detached-tagged protected; do
  [[ ! -e "$worktree_base/$name" ]]
done
for name in race recent-file recent-session invalid missing claude mixed dirty untracked unreadable running process locked detached-unique; do
  [[ -d "$worktree_base/$name" ]]
done
for branch in old old-upstream old-base-fallback; do
  if git -C "$main_repo" show-ref --verify --quiet "refs/heads/$branch"; then
    echo "merged branch was kept: $branch" >&2
    exit 1
  fi
done
git -C "$main_repo" show-ref --verify --quiet refs/heads/old-unmerged
git -C "$main_repo" show-ref --verify --quiet refs/heads/release/old
git -C "$main_repo" show-ref --verify --quiet refs/tags/keep-commit

printf 'keep\n' >"$tmp_dir/mode"
run_prune --apply >/dev/null
[[ ! -e "$worktree_base/race" ]]
git -C "$main_repo" show-ref --verify --quiet refs/heads/race
printf 'test-prune-old-worktrees: OK\n'
