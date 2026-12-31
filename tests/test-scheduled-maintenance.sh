#!/usr/bin/env bash
# Check the log and exit code of the scheduled maintenance run, and that
# redefining its LaunchAgent never boots the job out from under itself.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHEZMOI_BIN="$(bash "$REPO_ROOT/tests/resolve-chezmoi.sh")"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

RELOAD="$TMP_DIR/reload"
"$CHEZMOI_BIN" -S "$REPO_ROOT/home" execute-template \
  <"$REPO_ROOT/home/run_onchange_after_maintenance.sh.tmpl" >"$RELOAD"

mkdir -p "$TMP_DIR/bin" "$TMP_DIR/home/Library/Logs"
cat >"$TMP_DIR/bin/mise" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >"$TEST_MISE_ARGS"
if read -r _; then exit 65; fi
exit "$TEST_MISE_EXIT"
EOS
cat >"$TMP_DIR/bin/launchctl" <<'EOS'
#!/usr/bin/env bash
if [ "$1" = print ]; then
  if [ -e "$TEST_JOB_RUNNING" ]; then echo '	state = running'; else echo '	state = not running'; fi
  exit 0
fi
printf '%s\n' "$1" >>"$TEST_LAUNCHCTL_CALLS"
EOS
printf '#!/usr/bin/env bash\necho Darwin\n' >"$TMP_DIR/bin/uname"
printf '#!/usr/bin/env bash\nexit 0\n' >"$TMP_DIR/bin/plutil"
# Shorten the reload script's polling interval.
printf '#!/usr/bin/env bash\nexec /bin/sleep 0.1\n' >"$TMP_DIR/bin/sleep"
chmod +x "$TMP_DIR/bin/"*

export HOME="$TMP_DIR/home"
export PATH="$TMP_DIR/bin:/usr/bin:/bin"
export TEST_MISE_ARGS="$TMP_DIR/mise-args"
export TEST_JOB_RUNNING="$TMP_DIR/job-running"
export TEST_LAUNCHCTL_CALLS="$TMP_DIR/launchctl-calls"

# The run records its start, end, and exit code, and returns that code. Its
# stdin is empty even when the caller's is not.
for expected in 0 3; do
  status=0
  TEST_MISE_EXIT=$expected bash \
    "$REPO_ROOT/home/dot_local/bin/executable_dotfiles-scheduled-maintenance" \
    >"$TMP_DIR/log" 2>&1 <<<'answer' || status=$?
  [ "$status" -eq "$expected" ] || fail "expected exit $expected, got $status"
  grep -Eq '^\[.+\] scheduled-maintenance START$' "$TMP_DIR/log" || fail "no START line"
  grep -Eq "^\[.+\] scheduled-maintenance END exit=$expected\$" "$TMP_DIR/log" || fail "no END line"
done
grep -Fxq 'run -C / maintenance --skip-casks' "$TEST_MISE_ARGS" ||
  fail "unexpected mise call: $(cat "$TEST_MISE_ARGS")"

# An apply while the job is idle reloads the job at once.
bash "$RELOAD" >/dev/null
[ "$(cat "$TEST_LAUNCHCTL_CALLS")" = $'bootout\nbootstrap' ] || fail "the idle job was not reloaded"

# An apply during a run returns without waiting and reloads afterwards.
: >"$TEST_LAUNCHCTL_CALLS"
touch "$TEST_JOB_RUNNING"
output="$(bash "$RELOAD")"
[[ "$output" == *'will be reloaded when this run ends'* ]] || fail "reload was not deferred: $output"
/bin/sleep 0.5
[ ! -s "$TEST_LAUNCHCTL_CALLS" ] || fail "the running job was booted out"
rm "$TEST_JOB_RUNNING"
for _ in $(seq 50); do
  grep -Fxq bootstrap "$TEST_LAUNCHCTL_CALLS" && break
  /bin/sleep 0.1
done
[ "$(cat "$TEST_LAUNCHCTL_CALLS")" = $'bootout\nbootstrap' ] || fail "the job was not reloaded after it ended"

echo 'test-scheduled-maintenance: OK'
