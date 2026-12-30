#!/usr/bin/env bash
# Test expanded worktree pruning scope, 7-day merged rule, safety guards, and verified archiving.

set -euo pipefail

repo_root=$(git rev-parse --show-toplevel)
prune_script="$repo_root/home/dot_local/bin/executable_prune-old-worktrees"
libexec_dir="$repo_root/home/dot_local/libexec/worktree-prune"
python_bin=$(python3 -c 'import sys; print(sys.executable)')
tmp_dir=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/prune-old-worktrees-scope.XXXXXX")" && pwd -P)
server_pid=""
process_pid=""
cleanup() {
  for pid in "$server_pid" "$process_pid"; do
    if [[ -n "$pid" ]]; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
  chmod -R u+rwx "$tmp_dir" 2>/dev/null || true
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

now_epoch=2000000000
day_sec=86400
old40=$((now_epoch - 40 * day_sec))
old15=$((now_epoch - 15 * day_sec))
old8=$((now_epoch - 8 * day_sec))
exact7=$((now_epoch - 7 * day_sec))
under7=$((now_epoch - 7 * day_sec + 1))

ts_iso() {
  date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ
}

remote_ghq="$tmp_dir/remote-ghq.git"
remote_build="$tmp_dir/remote-build.git"
ghq_root="$tmp_dir/ghq"
build_root="$tmp_dir/build"
ghq_repo="$ghq_root/github.com/example/ghq-app"
ghq_wt_base="${ghq_repo}-worktree"
build_repo="$build_root/build-app"
build_wt_base="${build_repo}-worktree"
fake_bin="$tmp_dir/bin"
fixtures="$tmp_dir/fixtures"
archive_root="$tmp_dir/archives"
test_home="$tmp_dir/home"

mkdir -p "$ghq_repo" "$ghq_wt_base" "$build_repo" "$build_wt_base" \
  "$fake_bin" "$fixtures/gh" "$archive_root" "$test_home"

init_repo() {
  local bare=$1 repo=$2 slug=$3
  git init -q --bare -b main "$bare"
  git init -q -b main "$repo"
  git -C "$repo" config user.email test@example.com
  git -C "$repo" config user.name Test
  git -C "$repo" remote add origin "git@github.com:${slug}.git"
  git -C "$repo" config "url.${bare}.insteadOf" "git@github.com:${slug}.git"
  printf 'base\n' >"$repo/README.md"
  printf '{}\n' >"$repo/package.json"
  printf '.env\n.env.*\n.tmp/\noutputs/\n*.png\nnode_modules/\n.venv/\nvenv/\ndist/\n__pycache__/\ncache/\n' >"$repo/.gitignore"
  printf 'SHARED_SECRET=same\n' >"$repo/.env"
  git -C "$repo" add README.md package.json .gitignore
  git -C "$repo" commit -qm initial
  git -C "$repo" push -q origin main
  git -C "$repo" remote set-head origin main
}

init_repo "$remote_ghq" "$ghq_repo" "example/ghq-app"
init_repo "$remote_build" "$build_repo" "example/build-app"

touch_wt() {
  local wt=$1 epoch=$2
  touch -d "@$epoch" "$wt/README.md" "$wt/package.json" "$wt/.gitignore"
  [[ ! -f "$wt/.env" ]] || touch -d "@$epoch" "$wt/.env"
}

add_commit() {
  local wt=$1 msg=$2
  printf '%s\n' "$msg" >"$wt/$msg.txt"
  git -C "$wt" add "$msg.txt"
  git -C "$wt" commit -qm "$msg"
}

# --- Build worktrees (in --extra-root) ---
# 1) Merged, no CCV session, 8 days old -> candidate
git -C "$build_repo" worktree add -qb build-merged-nosession "$build_wt_base/build-merged-nosession" main
touch_wt "$build_wt_base/build-merged-nosession" "$old8"

# 2) Unmerged, no CCV session, 40 days old -> KEEP not-merged
git -C "$build_repo" worktree add -qb build-unmerged-old "$build_wt_base/build-unmerged-old" main
add_commit "$build_wt_base/build-unmerged-old" "unmerged-work"
touch -d "@$old40" "$build_wt_base/build-unmerged-old"/{README.md,package.json,.gitignore,unmerged-work.txt}

# 3) Unmerged, WITH CCV session, 40 days old in ~/build -> KEEP not-merged (30d applies only to ~/ghq)
git -C "$build_repo" worktree add -qb build-unmerged-ccv-old "$build_wt_base/build-unmerged-ccv-old" main
add_commit "$build_wt_base/build-unmerged-ccv-old" "unmerged-ccv"
touch -d "@$old40" "$build_wt_base/build-unmerged-ccv-old"/{README.md,package.json,.gitignore,unmerged-ccv.txt}

# 4) 7-day boundary: exact 7 days + git gc rewriting metadata to now -> candidate
git -C "$build_repo" worktree add -qb merged-exact-7d "$build_wt_base/merged-exact-7d" main
touch_wt "$build_wt_base/merged-exact-7d" "$exact7"
git_dir_7d=$(git -C "$build_wt_base/merged-exact-7d" rev-parse --path-format=absolute --git-dir)
mkdir -p "$git_dir_7d/logs"
touch -d "@$now_epoch" "$git_dir_7d/index" "$git_dir_7d/HEAD" "$git_dir_7d/logs/HEAD"

# 5) 7-day boundary: 7d - 1s on tracked file -> KEEP recent-file
git -C "$build_repo" worktree add -qb merged-under-7d-file "$build_wt_base/merged-under-7d-file" main
touch_wt "$build_wt_base/merged-under-7d-file" "$under7"

# 6) 7-day boundary: 7d - 1s on CCV session -> KEEP recent-session
git -C "$build_repo" worktree add -qb merged-under-7d-session "$build_wt_base/merged-under-7d-session" main
touch_wt "$build_wt_base/merged-under-7d-session" "$old8"

# 7) 7-day boundary: 7d - 1s on non-regenerable ignored output -> KEEP recent-file
git -C "$build_repo" worktree add -qb merged-under-7d-ignored "$build_wt_base/merged-under-7d-ignored" main
mkdir -p "$build_wt_base/merged-under-7d-ignored/outputs"
printf 'fresh-output\n' >"$build_wt_base/merged-under-7d-ignored/outputs/recent.csv"
touch_wt "$build_wt_base/merged-under-7d-ignored" "$old8"
touch -d "@$under7" "$build_wt_base/merged-under-7d-ignored/outputs/recent.csv"

# 8) Squash-merged PR into main with exact HEAD match -> candidate
git -C "$build_repo" worktree add -qb squash-merged "$build_wt_base/squash-merged" main
add_commit "$build_wt_base/squash-merged" "squash-change"
squash_oid=$(git -C "$build_wt_base/squash-merged" rev-parse HEAD)
touch -d "@$old8" "$build_wt_base/squash-merged"/{README.md,package.json,.gitignore,squash-change.txt}

# 9) Squash-merged PR into non-default base branch -> KEEP not-merged
git -C "$build_repo" worktree add -qb squash-other-base "$build_wt_base/squash-other-base" main
add_commit "$build_wt_base/squash-other-base" "other-base"
other_base_oid=$(git -C "$build_wt_base/squash-other-base" rev-parse HEAD)
touch -d "@$old40" "$build_wt_base/squash-other-base"/{README.md,package.json,.gitignore,other-base.txt}

# 10) Commit added AFTER squash merge -> KEEP not-merged
git -C "$build_repo" worktree add -qb squash-then-extra "$build_wt_base/squash-then-extra" main
add_commit "$build_wt_base/squash-then-extra" "part1"
squash_extra_pr_oid=$(git -C "$build_wt_base/squash-then-extra" rev-parse HEAD)
add_commit "$build_wt_base/squash-then-extra" "part2"
touch -d "@$old40" "$build_wt_base/squash-then-extra"/{README.md,package.json,.gitignore,part1.txt,part2.txt}

# 11) Closed (not merged) PR -> KEEP not-merged
git -C "$build_repo" worktree add -qb closed-pr-unmerged "$build_wt_base/closed-pr-unmerged" main
add_commit "$build_wt_base/closed-pr-unmerged" "closed-work"
touch -d "@$old40" "$build_wt_base/closed-pr-unmerged"/{README.md,package.json,.gitignore,closed-work.txt}

# 12) Open PR (even though HEAD == origin/main and 40d old) -> KEEP open-pr
git -C "$build_repo" worktree add -qb keep-open-pr "$build_wt_base/keep-open-pr" main
touch_wt "$build_wt_base/keep-open-pr" "$old40"

# 13) Keep conditions in build repo
git -C "$build_repo" worktree add -qb keep-active-session "$build_wt_base/keep-active-session" main
touch_wt "$build_wt_base/keep-active-session" "$old40"

git -C "$build_repo" worktree add -qb keep-active-process "$build_wt_base/keep-active-process" main
touch_wt "$build_wt_base/keep-active-process" "$old40"
(cd "$build_wt_base/keep-active-process" && exec sleep 120) &
process_pid=$!
for _ in {1..50}; do
  [[ $(readlink "/proc/$process_pid/cwd" 2>/dev/null || true) == "$build_wt_base/keep-active-process" ]] && break
  sleep 0.1
done

git -C "$build_repo" worktree add -qb keep-active-container "$build_wt_base/keep-active-container" main
mkdir -p "$build_wt_base/keep-active-container/outputs"
touch_wt "$build_wt_base/keep-active-container" "$old40"

git -C "$build_repo" worktree add -qb keep-dirty "$build_wt_base/keep-dirty" main
printf 'edited\n' >"$build_wt_base/keep-dirty/README.md"
touch_wt "$build_wt_base/keep-dirty" "$old40"

git -C "$build_repo" worktree add -qb keep-untracked "$build_wt_base/keep-untracked" main
printf 'untracked\n' >"$build_wt_base/keep-untracked/new.txt"
touch_wt "$build_wt_base/keep-untracked" "$old40"
touch -d "@$old40" "$build_wt_base/keep-untracked/new.txt"

git -C "$build_repo" worktree add -q --detach "$build_wt_base/keep-detached-unique" main
add_commit "$build_wt_base/keep-detached-unique" "orphan"
touch -d "@$old40" "$build_wt_base/keep-detached-unique"/{README.md,package.json,.gitignore,orphan.txt}

git -C "$build_repo" worktree add -qb keep-locked "$build_wt_base/keep-locked" main
git -C "$build_repo" worktree lock "$build_wt_base/keep-locked"
touch_wt "$build_wt_base/keep-locked" "$old40"

git -C "$build_repo" worktree add -qb keep-git-unreadable "$build_wt_base/keep-git-unreadable" main
printf 'gitdir: %s/missing\n' "$tmp_dir" >"$build_wt_base/keep-git-unreadable/.git"
touch_wt "$build_wt_base/keep-git-unreadable" "$old40"

git -C "$build_repo" worktree add -qb keep-env-diff "$build_wt_base/keep-env-diff" main
printf 'SHARED_SECRET=DIFFERENT\n' >"$build_wt_base/keep-env-diff/.env"
touch_wt "$build_wt_base/keep-env-diff" "$old40"

git -C "$build_repo" worktree add -qb keep-env-extra "$build_wt_base/keep-env-extra" main
mkdir -p "$build_wt_base/keep-env-extra/dist"
printf 'LOCAL_ONLY=1\n' >"$build_wt_base/keep-env-extra/dist/.env.local"
touch_wt "$build_wt_base/keep-env-extra" "$old40"
touch -d "@$old40" "$build_wt_base/keep-env-extra/dist/.env.local"

git -C "$build_repo" worktree add -qb keep-env-symlink-other "$build_wt_base/keep-env-symlink-other" main
printf 'SHARED_SECRET=same\n' >"$tmp_dir/other-env"
ln -s "$tmp_dir/other-env" "$build_wt_base/keep-env-symlink-other/.env"
touch_wt "$build_wt_base/keep-env-symlink-other" "$old40"
touch -h -d "@$old40" "$build_wt_base/keep-env-symlink-other/.env"

git -C "$build_repo" worktree add -qb keep-recent-env "$build_wt_base/keep-recent-env" main
printf 'SHARED_SECRET=same\n' >"$build_wt_base/keep-recent-env/.env"
touch_wt "$build_wt_base/keep-recent-env" "$old40"
touch -d "@$under7" "$build_wt_base/keep-recent-env/.env"

git -C "$build_repo" worktree add -qb keep-undeletable "$build_wt_base/keep-undeletable" main
mkdir -p "$build_wt_base/keep-undeletable/cache/ro/item"
chmod 555 "$build_wt_base/keep-undeletable/cache/ro"
touch_wt "$build_wt_base/keep-undeletable" "$old40"

# 14) 100MB exact boundary & regenerable classification
git -C "$build_repo" worktree add -qb keep-100mb-exact "$build_wt_base/keep-100mb-exact" main
mkdir -p "$build_wt_base/keep-100mb-exact/.tmp"
truncate -s 100000000 "$build_wt_base/keep-100mb-exact/.tmp/exact100mb.bin"
touch_wt "$build_wt_base/keep-100mb-exact" "$old40"
touch -d "@$old40" "$build_wt_base/keep-100mb-exact/.tmp/exact100mb.bin"

git -C "$build_repo" worktree add -qb keep-venv-no-cfg "$build_wt_base/keep-venv-no-cfg" main
mkdir -p "$build_wt_base/keep-venv-no-cfg/venv"
truncate -s 100000000 "$build_wt_base/keep-venv-no-cfg/venv/data.bin"
touch_wt "$build_wt_base/keep-venv-no-cfg" "$old40"
touch -d "@$old40" "$build_wt_base/keep-venv-no-cfg/venv/data.bin"

git -C "$build_repo" worktree add -qb ok-under-100mb-boundary "$build_wt_base/ok-under-100mb-boundary" main
mkdir -p "$build_wt_base/ok-under-100mb-boundary/.tmp"
truncate -s 99999999 "$build_wt_base/ok-under-100mb-boundary/.tmp/almost100mb.bin"
touch_wt "$build_wt_base/ok-under-100mb-boundary" "$old40"
touch -d "@$old40" "$build_wt_base/ok-under-100mb-boundary/.tmp/almost100mb.bin"

git -C "$build_repo" worktree add -qb ok-regenerable-huge "$build_wt_base/ok-regenerable-huge" main
mkdir -p "$build_wt_base/ok-regenerable-huge"/{node_modules/pkg,.venv/lib,venv/lib,dist,__pycache__}
printf 'home = /usr/bin\n' >"$build_wt_base/ok-regenerable-huge/venv/pyvenv.cfg"
truncate -s 120000000 "$build_wt_base/ok-regenerable-huge/node_modules/pkg/big.bin"
truncate -s 60000000 "$build_wt_base/ok-regenerable-huge/.venv/lib/big.so"
truncate -s 50000000 "$build_wt_base/ok-regenerable-huge/venv/lib/big.so"
printf 'bundle\n' >"$build_wt_base/ok-regenerable-huge/dist/app.js"
printf 'bytecode\n' >"$build_wt_base/ok-regenerable-huge/__pycache__/a.pyc"
printf 'SHARED_SECRET=same\n' >"$build_wt_base/ok-regenerable-huge/.env"
touch_wt "$build_wt_base/ok-regenerable-huge" "$old40"

git -C "$build_repo" worktree add -qb ok-archive-small "$build_wt_base/ok-archive-small" main
mkdir -p "$build_wt_base/ok-archive-small"/{.tmp,outputs/sub,outputs/build,node_modules/pkg}
printf '{"score": 0.91}\n' >"$build_wt_base/ok-archive-small/.tmp/metrics.json"
printf 'PNGDATA\n' >"$build_wt_base/ok-archive-small/.tmp/shot.png"
printf 'a,b\n1,2\n' >"$build_wt_base/ok-archive-small/outputs/sub/result.csv"
printf 'nested-build-data\n' >"$build_wt_base/ok-archive-small/outputs/build/user.csv"
ln -s sub/result.csv "$build_wt_base/ok-archive-small/outputs/latest.csv"
printf 'module.exports = 1;\n' >"$build_wt_base/ok-archive-small/node_modules/pkg/index.js"
printf 'SHARED_SECRET=same\n' >"$build_wt_base/ok-archive-small/.env"
touch_wt "$build_wt_base/ok-archive-small" "$old40"
touch -d "@$old40" "$build_wt_base/ok-archive-small/.tmp/metrics.json" \
  "$build_wt_base/ok-archive-small/.tmp/shot.png" \
  "$build_wt_base/ok-archive-small/outputs/sub/result.csv" \
  "$build_wt_base/ok-archive-small/outputs/build/user.csv"
touch -h -d "@$old40" "$build_wt_base/ok-archive-small/outputs/latest.csv"

# 15) Pre-delete race candidates
git -C "$build_repo" worktree add -qb race-late-dirty "$build_wt_base/race-late-dirty" main
touch_wt "$build_wt_base/race-late-dirty" "$old40"

git -C "$build_repo" worktree add -qb race-late-container "$build_wt_base/race-late-container" main
touch_wt "$build_wt_base/race-late-container" "$old40"

# --- ghq worktrees (in --ghq-root) ---
git -C "$ghq_repo" worktree add -qb ghq-ccv-unmerged-40d "$ghq_wt_base/ghq-ccv-unmerged-40d" main
add_commit "$ghq_wt_base/ghq-ccv-unmerged-40d" "legacy40"
touch -d "@$old40" "$ghq_wt_base/ghq-ccv-unmerged-40d"/{README.md,package.json,.gitignore,legacy40.txt}

git -C "$ghq_repo" worktree add -qb ghq-ccv-unmerged-15d "$ghq_wt_base/ghq-ccv-unmerged-15d" main
add_commit "$ghq_wt_base/ghq-ccv-unmerged-15d" "legacy15"
touch -d "@$old15" "$ghq_wt_base/ghq-ccv-unmerged-15d"/{README.md,package.json,.gitignore,legacy15.txt}

git -C "$ghq_repo" worktree add -qb ghq-nosession-unmerged-40d "$ghq_wt_base/ghq-nosession-unmerged-40d" main
add_commit "$ghq_wt_base/ghq-nosession-unmerged-40d" "nosess-unmerged"
touch -d "@$old40" "$ghq_wt_base/ghq-nosession-unmerged-40d"/{README.md,package.json,.gitignore,nosess-unmerged.txt}

git -C "$ghq_repo" worktree add -qb ghq-nosession-merged "$ghq_wt_base/ghq-nosession-merged" main
touch_wt "$ghq_wt_base/ghq-nosession-merged" "$old8"

git -C "$ghq_repo" worktree add -qb ghq-custom-unmerged "$ghq_root/github.com/example/ghq-app-custom-unmerged" main
add_commit "$ghq_root/github.com/example/ghq-app-custom-unmerged" "custom-unmerged"
touch -d "@$old40" "$ghq_root/github.com/example/ghq-app-custom-unmerged"/{README.md,package.json,.gitignore,custom-unmerged.txt}

git -C "$ghq_repo" worktree add -qb ghq-custom-merged "$ghq_root/github.com/example/ghq-app-custom-merged" main
touch_wt "$ghq_root/github.com/example/ghq-app-custom-merged" "$old8"

# --- Mock gh fixtures ---
cat >"$fixtures/gh/example_build-app.open.json" <<JSON
[
  {"number": 10, "headRefName": "keep-open-pr", "headRefOid": "$(git -C "$build_wt_base/keep-open-pr" rev-parse HEAD)"}
]
JSON
cat >"$fixtures/gh/example_build-app.merged.json" <<JSON
[
  {"number": 21, "headRefName": "squash-merged", "headRefOid": "$squash_oid", "baseRefName": "main"},
  {"number": 22, "headRefName": "squash-other-base", "headRefOid": "$other_base_oid", "baseRefName": "feature-base"},
  {"number": 23, "headRefName": "squash-then-extra", "headRefOid": "$squash_extra_pr_oid", "baseRefName": "main"}
]
JSON
printf '[]\n' >"$fixtures/gh/example_ghq-app.open.json"
printf '[]\n' >"$fixtures/gh/example_ghq-app.merged.json"

cat >"$fake_bin/gh" <<SH
#!/usr/bin/env bash
[[ -z "\${FAKE_GH_FAIL:-}" ]] || { echo 'gh: network unreachable' >&2; exit 1; }
repo=""
state=""
while [[ \$# -gt 0 ]]; do
  case "\$1" in
    -R) repo=\$2; shift 2 ;;
    --state) state=\$2; shift 2 ;;
    *) shift ;;
  esac
done
key=\${repo//\//_}
cat "$fixtures/gh/\${key}.\${state}.json" 2>/dev/null || echo '[]'
SH

cat >"$fake_bin/docker" <<SH
#!/usr/bin/env bash
[[ -z "\${FAKE_DOCKER_FAIL:-}" ]] || { echo 'docker daemon error' >&2; exit 1; }
if [[ "\$1" == "ps" ]]; then
  printf 'cid-active\n'
  [[ -z "\${FAKE_LATE_CONTAINER:-}" || ! -f "$tmp_dir/apply-refreshed" ]] || printf 'cid-late\n'
  exit 0
fi
if [[ "\$1" == "inspect" ]]; then
  if [[ -n "\${FAKE_LATE_CONTAINER:-}" && -f "$tmp_dir/apply-refreshed" ]]; then
    cat <<JSON
[
  {"Mounts": [{"Source": "$build_wt_base/keep-active-container/outputs"}], "Config": {"Labels": {}}},
  {"Mounts": [{"Source": "$build_wt_base/race-late-container"}], "Config": {"Labels": {}}}
]
JSON
  else
    cat <<JSON
[
  {"Mounts": [{"Source": "$build_wt_base/keep-active-container/outputs"}], "Config": {"Labels": {}}}
]
JSON
  fi
  exit 0
fi
exit 0
SH
chmod +x "$fake_bin/gh" "$fake_bin/docker"

# --- Mock CCV server ---
python3 - "$tmp_dir" "$ghq_repo" "$build_repo" \
  "$(ts_iso "$old40")" "$(ts_iso "$old15")" "$(ts_iso "$old8")" "$(ts_iso "$under7")" <<'PY' &
import http.server
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
ghq_repo, build_repo = sys.argv[2], sys.argv[3]
t40, t15, t8, t_under7 = sys.argv[4:8]
ghq_wt = Path(f"{ghq_repo}-worktree")
build_wt = Path(f"{build_repo}-worktree")

def entry(path, main_repo, name, ts):
    return {
        "id": name,
        "lastModifiedAt": ts,
        "source": {"kind": "provider-virtual", "agent": "codex"},
        "meta": {"isWorktree": True, "projectPath": str(path), "mainRepoPath": main_repo},
    }

projects = [
    entry(ghq_wt / "ghq-ccv-unmerged-40d", ghq_repo, "ghq-ccv-unmerged-40d", t40),
    entry(ghq_wt / "ghq-ccv-unmerged-15d", ghq_repo, "ghq-ccv-unmerged-15d", t15),
    entry(Path(ghq_repo).parent / "ghq-app-custom-unmerged", ghq_repo, "ghq-custom-unmerged", t40),
    entry(build_wt / "build-unmerged-ccv-old", build_repo, "build-unmerged-ccv-old", t40),
    entry(build_wt / "merged-under-7d-session", build_repo, "merged-under-7d-session", t_under7),
    entry(build_wt / "keep-active-session", build_repo, "keep-active-session", t40),
    entry(build_wt / "keep-open-pr", build_repo, "keep-open-pr", t40),
    entry(build_wt / "squash-merged", build_repo, "squash-merged", t8),
]

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def do_GET(self):
        if self.path == "/api/worktree-cleanup/config":
            data = {"config": {"enabled": True, "retentionDays": 30, "deleteBranchMode": "merged"}}
        elif self.path == "/api/agents/session-processes":
            data = {"processes": [{"projectId": "keep-active-session", "status": "running", "cwd": None}]}
        elif self.path == "/api/projects":
            req_file = root / "requests"
            count = int(req_file.read_text()) + 1 if req_file.exists() else 1
            req_file.write_text(str(count))
            if count >= 2 and (root / "trigger-races").exists():
                (build_wt / "race-late-dirty" / "README.md").write_text("late-edit\n")
                (root / "apply-refreshed").write_text("1")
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
  PATH="$fake_bin:$PATH" HOME="$test_home" CODEX_HOME='' XDG_DATA_HOME="$test_home/.local/share" \
    "$python_bin" "$prune_script" \
    --ghq-root "$ghq_root" \
    --extra-root "$build_root" \
    --archive-root "$archive_root" \
    --min-archive-free-bytes 1048576 \
    --ccv-origin "http://127.0.0.1:$(<"$tmp_dir/port")" \
    --now-epoch "$now_epoch" "$@"
}

# --- Test 1: Dry-run checks every keep reason, 7d boundary, squash, 100MB boundary ---
dry_out=$(run_prune)
expect_line() {
  local expected=$1 output=$2
  grep -Fxq "$expected" <<<"$output" || {
    echo "missing expected line: $expected" >&2
    printf '%s\n' "$output" >&2
    exit 1
  }
}

for wt in \
  "$build_wt_base/build-merged-nosession" \
  "$build_wt_base/merged-exact-7d" \
  "$build_wt_base/squash-merged" \
  "$build_wt_base/ok-under-100mb-boundary" \
  "$build_wt_base/ok-regenerable-huge" \
  "$build_wt_base/ok-archive-small" \
  "$build_wt_base/race-late-dirty" \
  "$build_wt_base/race-late-container" \
  "$ghq_wt_base/ghq-ccv-unmerged-40d" \
  "$ghq_wt_base/ghq-nosession-merged" \
  "$ghq_root/github.com/example/ghq-app-custom-merged"; do
  expect_line "CANDIDATE $wt" "$dry_out"
done

for check in \
  "not-merged $build_wt_base/build-unmerged-old" \
  "not-merged $build_wt_base/build-unmerged-ccv-old" \
  "recent-file $build_wt_base/merged-under-7d-file" \
  "recent-session $build_wt_base/merged-under-7d-session" \
  "recent-file $build_wt_base/merged-under-7d-ignored" \
  "not-merged $build_wt_base/squash-other-base" \
  "not-merged $build_wt_base/squash-then-extra" \
  "not-merged $build_wt_base/closed-pr-unmerged" \
  "open-pr $build_wt_base/keep-open-pr" \
  "active-session $build_wt_base/keep-active-session" \
  "active-process $build_wt_base/keep-active-process" \
  "active-container $build_wt_base/keep-active-container" \
  "uncommitted-changes $build_wt_base/keep-dirty" \
  "uncommitted-changes $build_wt_base/keep-untracked" \
  "unreferenced-detached-head $build_wt_base/keep-detached-unique" \
  "locked-worktree $build_wt_base/keep-locked" \
  "git-unreadable $build_wt_base/keep-git-unreadable" \
  "env-differs $build_wt_base/keep-env-diff" \
  "env-differs $build_wt_base/keep-env-extra" \
  "env-differs $build_wt_base/keep-env-symlink-other" \
  "recent-file $build_wt_base/keep-recent-env" \
  "undeletable-content $build_wt_base/keep-undeletable" \
  "large-untracked-data $build_wt_base/keep-100mb-exact" \
  "large-untracked-data $build_wt_base/keep-venv-no-cfg" \
  "recent-session $ghq_wt_base/ghq-ccv-unmerged-15d" \
  "not-merged $ghq_wt_base/ghq-nosession-unmerged-40d" \
  "not-merged $ghq_root/github.com/example/ghq-app-custom-unmerged"; do
  expect_line "KEEP $check" "$dry_out"
done

# Dry-run must never create anything in archive_root and must never target main repos.
[[ -z "$(ls -A "$archive_root")" ]]
for forbidden_repo in "$build_repo" "$ghq_repo"; do
  if grep -Eq "^(CANDIDATE|KEEP [^ ]+) ${forbidden_repo}$" <<<"$dry_out"; then
    echo "main repository appeared in output: $forbidden_repo" >&2
    exit 1
  fi
done

# --- Test 2: GitHub unreachable keeps all GitHub-backed worktrees and exits non-zero ---
if FAKE_GH_FAIL=1 run_prune --apply >"$tmp_dir/gh-down.out" 2>"$tmp_dir/gh-down.err"; then
  echo "expected GitHub unreachable to return non-zero" >&2
  exit 1
fi
gh_down_out=$(cat "$tmp_dir/gh-down.out")
expect_line "KEEP github-unreachable $build_wt_base/build-merged-nosession" "$gh_down_out"
expect_line "KEEP github-unreachable $build_wt_base/squash-merged" "$gh_down_out"
expect_line "KEEP github-unreachable $ghq_wt_base/ghq-ccv-unmerged-40d" "$gh_down_out"
expect_line "APPLIED removed=0 candidates=0 inspected=38" "$gh_down_out"
[[ -d "$build_wt_base/build-merged-nosession" ]]
[[ -d "$ghq_wt_base/ghq-ccv-unmerged-40d" ]]

# --- Test 3: Docker failure fails safe ---
if FAKE_DOCKER_FAIL=1 run_prune >"$tmp_dir/docker-fail.out" 2>"$tmp_dir/docker-fail.err"; then
  echo "expected docker failure to return non-zero" >&2
  exit 1
fi
expect_line "KEEP container-check-failed $build_wt_base/build-merged-nosession" "$(cat "$tmp_dir/docker-fail.out")"

# --- Test 4: Missing archive destination, symlink subdir, inside candidate, insufficient space, max=0 ---
if run_prune --archive-root "$tmp_dir/nonexistent-archive" >"$tmp_dir/miss-arch.out"; then
  echo "expected missing archive root to return non-zero" >&2
  exit 1
fi
expect_line "KEEP archive-unavailable $build_wt_base/ok-archive-small" "$(cat "$tmp_dir/miss-arch.out")"
expect_line "CANDIDATE $build_wt_base/ok-regenerable-huge" "$(cat "$tmp_dir/miss-arch.out")"

symlink_arch_root="$tmp_dir/symlink-arch-root"
symlink_target="$tmp_dir/symlink-target"
mkdir -p "$symlink_arch_root" "$symlink_target"
chmod 755 "$symlink_target"
ln -s "$symlink_target" "$symlink_arch_root/worktree-prune"
if run_prune --archive-root "$symlink_arch_root" >"$tmp_dir/sym-arch.out"; then
  echo "expected symlink worktree-prune dir to return non-zero" >&2
  exit 1
fi
expect_line "KEEP archive-unavailable $build_wt_base/ok-archive-small" "$(cat "$tmp_dir/sym-arch.out")"
[[ "$(stat -c %a "$symlink_target")" == "755" ]]

inside_arch_out=$(run_prune --archive-root "$build_wt_base/ok-archive-small/.tmp")
expect_line "KEEP contains-kept-worktree $build_wt_base/ok-archive-small" "$inside_arch_out"

if run_prune --min-archive-free-bytes 999999999999999999 >"$tmp_dir/no-space.out"; then
  echo "expected insufficient archive space to return non-zero" >&2
  exit 1
fi
expect_line "KEEP archive-insufficient-space $build_wt_base/ok-archive-small" "$(cat "$tmp_dir/no-space.out")"

zero_limit_out=$(run_prune --max-archive-bytes 0)
expect_line "KEEP large-untracked-data $build_wt_base/ok-archive-small" "$zero_limit_out"
expect_line "CANDIDATE $build_wt_base/ok-regenerable-huge" "$zero_limit_out"

# --- Test 5: Archive verification mismatch keeps worktree & cleans up partial archive ---
"$python_bin" -B - "$libexec_dir" "$build_wt_base/ok-archive-small" "$build_repo" "$archive_root" "$now_epoch" <<'PY'
import sys
from pathlib import Path

sys.path.insert(0, sys.argv[1])
from worktree_archive import ArchiveError, archive_and_verify, inspect_ignored_content

wt = Path(sys.argv[2])
repo = Path(sys.argv[3])
archive_root = Path(sys.argv[4])
now_epoch = float(sys.argv[5])

ignored = inspect_ignored_content(wt, repo)
assert not ignored.env_differs
assert len(ignored.non_regen_files) == 5
assert len({e.rel_path for e in ignored.non_regen_files}) == 5
assert any(e.rel_path == "outputs/build/user.csv" for e in ignored.non_regen_files)

def corrupt_copy(archive_dir: Path) -> None:
    target = archive_dir / "files" / ".tmp" / "metrics.json"
    target.write_bytes(b"CORRUPTED")

failed = False
try:
    archive_and_verify(
        wt,
        ignored.non_regen_files,
        archive_root,
        {"mainRepoPath": str(repo)},
        now_epoch=now_epoch,
        min_free_margin_bytes=1024,
        after_copy_hook=corrupt_copy,
    )
except ArchiveError as err:
    assert "mismatch" in str(err)
    failed = True
assert failed, "archive_and_verify must fail when copied content does not match"
prune_dir = archive_root / "worktree-prune"
assert not list(prune_dir.iterdir()), "partial archive directory must be removed on mismatch"
assert wt.is_dir()
PY
rm -rf "$archive_root/worktree-prune"

# Remove the 99.999999MB sparse test file before apply so apply test stays fast and focused on real content.
git -C "$build_repo" worktree remove --force "$build_wt_base/ok-under-100mb-boundary"
git -C "$build_repo" branch -D ok-under-100mb-boundary >/dev/null

# --- Test 6: Apply with verified archiving and pre-delete race re-checks ---
printf '0\n' >"$tmp_dir/requests"
touch "$tmp_dir/trigger-races"
apply_out=$(FAKE_LATE_CONTAINER=1 run_prune --apply)

expect_line "KEEP-UPDATED uncommitted-changes $build_wt_base/race-late-dirty" "$apply_out"
expect_line "KEEP-UPDATED active-container $build_wt_base/race-late-container" "$apply_out"
expect_line "REMOVED $build_wt_base/build-merged-nosession" "$apply_out"
expect_line "REMOVED $build_wt_base/merged-exact-7d" "$apply_out"
expect_line "REMOVED $build_wt_base/squash-merged" "$apply_out"
expect_line "DELETED-BRANCH squash-merged merged-into=pr-21-merged" "$apply_out"
expect_line "REMOVED $build_wt_base/ok-regenerable-huge" "$apply_out"
expect_line "REMOVED $build_wt_base/ok-archive-small" "$apply_out"
expect_line "REMOVED $ghq_wt_base/ghq-ccv-unmerged-40d" "$apply_out"
expect_line "REMOVED $ghq_wt_base/ghq-nosession-merged" "$apply_out"
expect_line "REMOVED $ghq_root/github.com/example/ghq-app-custom-merged" "$apply_out"
expect_line "APPLIED removed=8 inspected=37" "$apply_out"

# Main repos and all kept/raced worktrees must still exist.
[[ -d "$build_repo" && -d "$ghq_repo" ]]
[[ -d "$build_wt_base/race-late-dirty" && -d "$build_wt_base/race-late-container" ]]
[[ -d "$build_wt_base/keep-open-pr" && -d "$build_wt_base/keep-env-diff" ]]
[[ -d "$build_wt_base/keep-100mb-exact" && -d "$build_wt_base/keep-active-container" ]]
[[ -d "$build_wt_base/squash-then-extra" && -d "$build_wt_base/closed-pr-unmerged" ]]
[[ -d "$ghq_wt_base/ghq-nosession-unmerged-40d" && -d "$ghq_wt_base/ghq-ccv-unmerged-15d" ]]

# Verify archive contents, permissions, manifest, and .env / node_modules exclusion.
"$python_bin" -B - "$archive_root/worktree-prune" "$build_wt_base/ok-archive-small" <<'PY'
import json
import os
import stat
import sys
from pathlib import Path

base = Path(sys.argv[1])
orig_wt = sys.argv[2]
entries = list(base.iterdir())
assert len(entries) == 1, f"expected exactly 1 archive (only ok-archive-small), found {entries}"
archive_dir = entries[0]
assert "ok-archive-small" in archive_dir.name
assert (base.stat().st_mode & 0o777) == 0o700
assert (archive_dir.stat().st_mode & 0o777) == 0o700

files_root = archive_dir / "files"
assert (files_root.stat().st_mode & 0o777) == 0o700
metrics = files_root / ".tmp" / "metrics.json"
csv_file = files_root / "outputs" / "sub" / "result.csv"
link_file = files_root / "outputs" / "latest.csv"
assert metrics.read_text() == '{"score": 0.91}\n'
assert csv_file.read_text() == 'a,b\n1,2\n'
assert (metrics.stat().st_mode & 0o777) == 0o600
assert (csv_file.stat().st_mode & 0o777) == 0o600
assert link_file.is_symlink() and os.readlink(link_file) == "sub/result.csv"
assert not (files_root / ".env").exists(), ".env must never be archived"
assert not (files_root / "node_modules").exists(), "node_modules must never be archived"

manifest_path = archive_dir / "manifest.json"
assert (manifest_path.stat().st_mode & 0o777) == 0o600
manifest = json.loads(manifest_path.read_text())
assert manifest["worktreePath"] == orig_wt
assert manifest["fileCount"] == 5
assert manifest["branch"] == "ok-archive-small"
assert (files_root / "outputs" / "build" / "user.csv").read_text() == "nested-build-data\n"
PY

# --- Test 7: End-to-end --apply keeps worktree on archive verification mismatch ---
git -C "$build_repo" worktree add -qb mismatch-apply "$build_wt_base/mismatch-apply" main
mkdir -p "$build_wt_base/mismatch-apply/.tmp"
printf 'important-data\n' >"$build_wt_base/mismatch-apply/.tmp/data.txt"
touch_wt "$build_wt_base/mismatch-apply" "$old40"
touch -d "@$old40" "$build_wt_base/mismatch-apply/.tmp/data.txt"
mismatch_archive="$tmp_dir/mismatch-archives"
mkdir -p "$mismatch_archive"
PATH="$fake_bin:$PATH" HOME="$test_home" CODEX_HOME='' XDG_DATA_HOME="$test_home/.local/share" \
  "$python_bin" -B - "$prune_script" "$ghq_root" "$build_root" "$mismatch_archive" \
  "http://127.0.0.1:$(<"$tmp_dir/port")" "$now_epoch" "$build_wt_base/mismatch-apply" <<'PY'
import io
import runpy
import sys
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

script, ghq_root, build_root, archive_root, origin, now_epoch, target_wt = sys.argv[1:8]
ns = runpy.run_path(script)
orig_archive = ns["archive_and_verify"]

def corrupting_archive(*args, **kwargs):
    def corrupt(archive_dir: Path) -> None:
        (archive_dir / "files" / ".tmp" / "data.txt").write_bytes(b"corrupted")
    kwargs["after_copy_hook"] = corrupt
    return orig_archive(*args, **kwargs)

ns["main"].__globals__["archive_and_verify"] = corrupting_archive
sys.argv = [
    script,
    "--apply",
    "--ghq-root", ghq_root,
    "--extra-root", build_root,
    "--archive-root", archive_root,
    "--min-archive-free-bytes", "1048576",
    "--ccv-origin", origin,
    "--now-epoch", now_epoch,
]
stdout_buf, stderr_buf = io.StringIO(), io.StringIO()
with (
    ThreadPoolExecutor(max_workers=2) as walkers,
    ThreadPoolExecutor(max_workers=2) as pool,
    redirect_stdout(stdout_buf),
    redirect_stderr(stderr_buf),
):
    rc = ns["main"](pool, walkers)
assert rc == 1, f"expected exit 1 on archive mismatch, got {rc}"
assert f"KEEP-UPDATED archive-verification-failed {target_wt}" in stdout_buf.getvalue(), stdout_buf.getvalue()
assert Path(target_wt).is_dir(), "worktree must be kept when archive verification fails"
assert not list((Path(archive_root) / "worktree-prune").iterdir()), "partial archive must be cleaned up"

# Also test post-archive new file creation keeps worktree and cleans up archive.
def late_file_archive(*args, **kwargs):
    def add_late(_archive_dir: Path) -> None:
        (Path(target_wt) / ".tmp" / "added-during-archive.txt").write_text("late\n")
    kwargs["after_copy_hook"] = add_late
    return orig_archive(*args, **kwargs)

ns["main"].__globals__["archive_and_verify"] = late_file_archive
stdout_buf2, stderr_buf2 = io.StringIO(), io.StringIO()
with (
    ThreadPoolExecutor(max_workers=2) as walkers,
    ThreadPoolExecutor(max_workers=2) as pool,
    redirect_stdout(stdout_buf2),
    redirect_stderr(stderr_buf2),
):
    rc2 = ns["main"](pool, walkers)
assert rc2 == 0, f"expected clean keep on post-archive change, got {rc2}: {stderr_buf2.getvalue()}"
assert f"KEEP-UPDATED git-or-files-changed {target_wt}" in stdout_buf2.getvalue(), stdout_buf2.getvalue()
assert Path(target_wt).is_dir(), "worktree must be kept when a file is added during archive"
assert not list((Path(archive_root) / "worktree-prune").iterdir()), "archive must be cleaned up on post-archive race"
PY

printf 'test-prune-old-worktrees-scope: OK\n'
