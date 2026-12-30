#!/usr/bin/env bash

set -euo pipefail

repo_root=$(git rev-parse --show-toplevel)
prune_script="$repo_root/home/dot_local/bin/executable_prune-old-worktrees"
python_bin=$(python3 -c 'import sys; print(sys.executable)')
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
  chmod -R u+rwx "$tmp_dir"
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
printf '.env\ncache/\n' >"$main_repo/.gitignore"
git -C "$main_repo" add README.md .gitignore
git -C "$main_repo" commit -qm initial
git -C "$main_repo" update-ref refs/remotes/origin/main HEAD
git -C "$main_repo" update-ref refs/remotes/origin/staging HEAD

for name in old old-unmerged old-upstream old-base-fallback old-gone old-gone-unmerged \
  race recent-file recent-session invalid missing claude claude-old \
  claude-recent claude-broken mixed mixed-agy mixed-missing dirty untracked unreadable running process locked \
  undeletable undeletable-late empty-read-only; do
  git -C "$main_repo" worktree add -qb "$name" "$worktree_base/$name"
done
git -C "$main_repo" worktree add -qb release/old "$worktree_base/protected"
git -C "$main_repo" worktree add -q --detach "$worktree_base/detached-reachable" main
git -C "$main_repo" worktree add -q --detach "$worktree_base/detached-unique" main
git -C "$main_repo" worktree add -q --detach "$worktree_base/detached-tagged" main
git -C "$worktree_base/detached-unique" commit --allow-empty -qm unique
git -C "$worktree_base/detached-tagged" commit --allow-empty -qm tagged
git -C "$worktree_base/detached-tagged" tag keep-commit

for name in old-unmerged old-upstream old-base-fallback old-gone old-gone-unmerged; do
  git -C "$worktree_base/$name" commit --allow-empty -qm "$name"
done
git -C "$main_repo" branch upstream-target old-upstream
git -C "$main_repo" config branch.old-upstream.remote .
git -C "$main_repo" config branch.old-upstream.merge refs/heads/upstream-target
git -C "$main_repo" config branch.old-base-fallback.remote .
git -C "$main_repo" config branch.old-base-fallback.merge refs/heads/old-unmerged
git -C "$main_repo" update-ref refs/remotes/origin/staging refs/heads/old-base-fallback
git -C "$main_repo" update-ref refs/remotes/origin/main refs/heads/old-gone
git -C "$main_repo" remote add origin "$main_repo"
for name in old-gone old-gone-unmerged; do
  git -C "$main_repo" config "branch.$name.remote" origin
  git -C "$main_repo" config "branch.$name.merge" "refs/heads/remote-$name"
done

printf 'edited\n' >"$worktree_base/dirty/README.md"
printf 'untracked\n' >"$worktree_base/untracked/local.txt"
printf 'ignored\n' >"$main_repo/.env"
printf 'ignored\n' >"$worktree_base/old/.env"
mv "$worktree_base/unreadable/.git" "$tmp_dir/bad-worktree-gitfile"
git -C "$main_repo" worktree lock "$worktree_base/locked"
# A directory without write permission blocks the deletion of what it holds, but
# is itself deletable while empty. This matches another user's directories.
mkdir -p "$worktree_base"/{undeletable,undeletable-late}/cache/owned/entry "$worktree_base/empty-read-only/cache/owned"
chmod 555 "$worktree_base"/{undeletable,empty-read-only}/cache/owned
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

test_home="$tmp_dir/home"
mkdir -p "$test_home"
printf 'disabled\n' >"$tmp_dir/mode"
printf '0\n' >"$tmp_dir/requests"
python3 - "$tmp_dir" "$main_repo" "$old_timestamp" "$recent_timestamp" <<'PY' &
import http.server
import json
import os
import sqlite3
import sys
from datetime import datetime
from pathlib import Path

root = Path(sys.argv[1])
repo = sys.argv[2]
old, recent = sys.argv[3:5]
home = root / "home"

def project(path, name, timestamp=old):
    return {
        "id": name,
        "lastModifiedAt": timestamp,
        "source": {"kind": "provider-virtual", "agent": "codex"},
        "meta": {"isWorktree": True, "projectPath": str(path), "mainRepoPath": repo},
    }

paths = sorted(Path(f"{repo}-worktree").iterdir())
worktrees = Path(f"{repo}-worktree")
old_epoch = datetime.fromisoformat(old.replace("Z", "+00:00")).timestamp()
recent_epoch = datetime.fromisoformat(recent.replace("Z", "+00:00")).timestamp()

for name in ("claude", "claude-old", "claude-recent", "claude-broken", "mixed", "mixed-agy", "mixed-missing"):
    directory = home / ".claude" / "projects" / name
    directory.mkdir(parents=True)
    if name == "claude":
        continue
    transcript = directory / "session.jsonl"
    if name == "claude-broken":
        transcript.touch()
        continue
    epoch = recent_epoch if name == "claude-recent" else old_epoch
    row = {"type": "user", "cwd": str(worktrees / name)}
    transcript.write_text(json.dumps(row) + "\n")
    os.utime(transcript, (epoch, epoch))
    # Exercise both misleading directions of the directory timestamp.
    os.utime(directory, (recent_epoch, recent_epoch) if epoch == old_epoch else (old_epoch, old_epoch))

# Neither of these sessions appears as a provider project in the API.
codex = home / ".codex" / "sessions"
codex.mkdir(parents=True)
rollout = codex / "rollout-example.jsonl"
rollout.write_text(json.dumps({
    "type": "session_meta", "payload": {"id": "example", "cwd": str(worktrees / "mixed" / "src")},
}) + "\n")
os.utime(rollout, (old_epoch, old_epoch))
(codex.parent / "history.jsonl").write_text(json.dumps({"session_id": "example", "ts": recent_epoch}) + "\n")
agy = home / ".gemini" / "antigravity-cli" / "conversations"
agy.mkdir(parents=True)
database = agy / "example.db"
uri = (worktrees / "mixed-agy").as_uri().encode()
tag = bytes([7 << 3 | 2])
length = bytes([len(uri)]) if len(uri) < 128 else bytes([len(uri) & 127 | 128, len(uri) >> 7])
with sqlite3.connect(database) as conn:
    conn.execute("CREATE TABLE trajectory_metadata_blob (id TEXT, data BLOB)")
    conn.execute("INSERT INTO trajectory_metadata_blob VALUES ('main', ?)", (tag + length + uri,))
conn.close()
os.utime(database, (recent_epoch, recent_epoch))
cache = home / ".claude-code-viewer" / "cache"
cache.mkdir(parents=True)
(cache / "agy-session-map.json").write_text(json.dumps({
    "version": 1, "sessions": [{"sessionId": "agy:missing", "cwd": str(worktrees / "mixed-missing")}],
}))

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
            if mode == "apply" and count == 2:
                (worktrees / "undeletable-late" / "cache" / "owned").chmod(0o555)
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
                    if name.startswith(("claude", "mixed")):
                        item.pop("source")
                        item["claudeProjectPath"] = str(home / ".claude" / "projects" / name)
                    if name == "compare-failure" and mode != "compare-failure":
                        continue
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
mkdir -p "$tmp_dir/docker-bin"
cat >"$tmp_dir/docker-bin/docker" <<'SH'
#!/usr/bin/env bash
exit 0
SH
chmod +x "$tmp_dir/docker-bin/docker"
mkdir -p "$tmp_dir/archives"
run_prune() {
  PATH="$tmp_dir/docker-bin:$PATH" HOME="$test_home" CODEX_HOME='' XDG_DATA_HOME="$test_home/.local/share" \
    "$python_bin" "$prune_script" --ghq-root "$ghq_root" \
    --archive-root "$tmp_dir/archives" \
    --ccv-origin "http://127.0.0.1:$(<"$tmp_dir/port")" --now-epoch "$now_epoch" "$@"
}

grep -Fxq 'DISABLED worktree cleanup is disabled in CCV' <<<"$(run_prune)"
[[ $(<"$tmp_dir/requests") == 0 ]]

printf 'dry\n' >"$tmp_dir/mode"
dry_run=$(run_prune)
[[ $(<"$tmp_dir/requests") == 1 ]]
for name in old old-unmerged old-upstream old-base-fallback old-gone old-gone-unmerged \
  race detached-reachable detached-tagged protected claude-old undeletable-late empty-read-only; do
  grep -Fxq "CANDIDATE $worktree_base/$name" <<<"$dry_run"
  [[ -d "$worktree_base/$name" ]]
done
for check in 'active-session running' 'active-process process' 'uncommitted-changes dirty' \
  'uncommitted-changes untracked' 'unreferenced-detached-head detached-unique' \
  'git-unreadable unreadable' 'invalid-session-time invalid' 'invalid-session-time missing' \
  'unverified-session-time claude' 'unverified-session-time claude-broken' \
  'unverified-session-time mixed-missing' \
  'recent-session claude-recent' 'recent-session mixed' 'recent-session mixed-agy' 'locked-worktree locked' \
  'recent-file recent-file' 'recent-session recent-session' 'undeletable-content undeletable'; do
  read -r reason name <<<"$check"
  grep -Fxq "KEEP $reason $worktree_base/$name" <<<"$dry_run"
done
grep -Fxq 'DRY-RUN candidates=13 inspected=31' <<<"$dry_run"

"$python_bin" - "$prune_script" "$main_repo" <<'PY'
from pathlib import Path
import runpy
import sys

prune = runpy.run_path(sys.argv[1])
repo = Path(sys.argv[2])
config = prune["CleanupConfig"](True, 30, "merged")
for branch, expected in (("old-gone", "refs/remotes/origin/main"), ("old-gone-unmerged", None)):
    path = Path(f"{repo}-worktree") / branch
    ref, oid = prune["branch_and_oid"](path)
    assert f"refs/remotes/origin/remote-{branch}" not in list(prune["branch_merge_targets"](repo, branch))
    state = prune["WorktreeState"](0, ref, oid)
    assert prune["merged_branch_target"](repo, state, config) == expected
    assert path.is_dir()
    assert prune["git_output"](repo, "rev-parse", f"refs/heads/{branch}") == oid

base = Path(f"{repo}-worktree")
assert not prune["has_undeletable_content"](base / "old")
base.chmod(0o555)
try:
    assert prune["has_undeletable_content"](base / "old")
finally:
    base.chmod(0o755)
PY

git -C "$main_repo" worktree add -qb compare-failure "$worktree_base/compare-failure"
git -C "$main_repo" config branch.compare-failure.remote origin
git -C "$main_repo" config branch.compare-failure.merge refs/heads/remote-compare-failure
blob=$(git -C "$main_repo" rev-parse HEAD:README.md)
git -C "$main_repo" update-ref refs/remotes/origin/remote-compare-failure "$blob"
touch -d "@$old_epoch" "$worktree_base/compare-failure"/{README.md,.gitignore}
printf 'compare-failure\n' >"$tmp_dir/mode"
if run_prune >"$tmp_dir/out" 2>"$tmp_dir/err"; then
  echo "an existing merge target that cannot be compared should fail" >&2
  exit 1
fi
grep -Fxq "KEEP merge-check-failed $worktree_base/compare-failure" "$tmp_dir/out"
grep -Fq 'failed to compare' "$tmp_dir/err"
[[ -d "$worktree_base/compare-failure" ]]
git -C "$main_repo" worktree remove --force "$worktree_base/compare-failure"
git -C "$main_repo" update-ref -d refs/remotes/origin/remote-compare-failure
git -C "$main_repo" branch -D compare-failure >/dev/null

if [[ ${1:-} == --dry-run-only ]]; then
  printf 'test-prune-old-worktrees: dry-run OK\n'
  exit 0
fi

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
grep -Fxq "KEEP undeletable-content $worktree_base/undeletable" <<<"$apply_output"
grep -Fxq "KEEP-UPDATED undeletable-content $worktree_base/undeletable-late" <<<"$apply_output"
for name in undeletable undeletable-late; do
  [[ -d "$worktree_base/$name/cache/owned/entry" ]]
  [[ $(git -C "$worktree_base/$name" rev-parse --show-toplevel) == "$worktree_base/$name" ]]
  [[ -z $(git -C "$worktree_base/$name" status --porcelain) ]]
done
grep -Fxq 'APPLIED removed=11 inspected=31' <<<"$apply_output"
for name in old old-unmerged old-upstream old-base-fallback old-gone old-gone-unmerged \
  detached-reachable detached-tagged protected claude-old empty-read-only; do
  [[ ! -e "$worktree_base/$name" ]]
done
for name in race recent-file recent-session invalid missing claude claude-recent claude-broken \
  mixed mixed-agy mixed-missing dirty untracked unreadable running process locked detached-unique; do
  [[ -d "$worktree_base/$name" ]]
done
for branch in old old-upstream old-base-fallback old-gone; do
  if git -C "$main_repo" show-ref --verify --quiet "refs/heads/$branch"; then
    echo "merged branch was kept: $branch" >&2
    exit 1
  fi
done
git -C "$main_repo" show-ref --verify --quiet refs/heads/old-unmerged
git -C "$main_repo" show-ref --verify --quiet refs/heads/old-gone-unmerged
git -C "$main_repo" show-ref --verify --quiet refs/heads/release/old
git -C "$main_repo" show-ref --verify --quiet refs/tags/keep-commit
[[ -s "$test_home/.claude/projects/claude-old/session.jsonl" ]]

printf 'keep\n' >"$tmp_dir/mode"
# A deletion that fails despite the permission check still fails the run.
mkdir -p "$tmp_dir/bin"
cat >"$tmp_dir/bin/git" <<SH
#!/usr/bin/env bash
[[ "\$*" != *"worktree remove"* ]] || { echo 'error: failed to delete' >&2; exit 255; }
exec "$(command -v git)" "\$@"
SH
chmod +x "$tmp_dir/bin/git"
if PATH="$tmp_dir/bin:$PATH" run_prune --apply >"$tmp_dir/out" 2>"$tmp_dir/err"; then
  echo "a failed deletion should fail the run" >&2
  exit 1
fi
grep -Fq "Error: cleanup failed for $worktree_base/race" "$tmp_dir/err"
grep -Eq '^APPLIED removed=0 inspected=[0-9]+$' "$tmp_dir/out"
run_prune --apply >/dev/null
[[ ! -e "$worktree_base/race" ]]
git -C "$main_repo" show-ref --verify --quiet refs/heads/race
printf 'test-prune-old-worktrees: OK\n'
