#!/usr/bin/env bash
# Regression test for the Codex skills symlink synchronization template.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

CHEZMOI_BIN="$(command -v chezmoi)" || {
  echo "test-codex-skills-link: chezmoi is required" >&2
  exit 1
}

FAKE_HOME="$TMP_DIR/home"
RENDERED="$TMP_DIR/codex-skills-link"

mkdir -p \
  "$FAKE_HOME/.claude/skills/my-pr" \
  "$FAKE_HOME/.claude/skills/custom" \
  "$FAKE_HOME/.claude/skills/stale-managed" \
  "$FAKE_HOME/.agents/skills/local-owned"
printf 'name: my-pr\n' >"$FAKE_HOME/.claude/skills/my-pr/SKILL.md"
printf 'local skill\n' >"$FAKE_HOME/.agents/skills/local-owned/SKILL.md"
printf 'stale-managed\n' >"$FAKE_HOME/.agents/skills/.codex-claude-managed-skills"

ln -s "$FAKE_HOME/.claude/skills/custom" \
  "$FAKE_HOME/.agents/skills/custom"
ln -s "$FAKE_HOME/.claude/skills/stale-managed" \
  "$FAKE_HOME/.agents/skills/stale-managed"

"$CHEZMOI_BIN" -S "$REPO_ROOT/home" execute-template \
  <"$REPO_ROOT/home/run_onchange_after_codex-skills-link.sh.tmpl" \
  >"$RENDERED"
chmod +x "$RENDERED"

HOME="$FAKE_HOME" "$RENDERED" >"$TMP_DIR/rendered-output" 2>&1

[ -L "$FAKE_HOME/.agents/skills/my-pr" ] ||
  fail "managed Codex skill link was not created"
[ "$(readlink "$FAKE_HOME/.agents/skills/my-pr")" = \
  "$FAKE_HOME/.claude/skills/my-pr" ] ||
  fail "managed Codex skill link points to the wrong path"
[ -d "$FAKE_HOME/.agents/skills/local-owned" ] &&
  [ ! -L "$FAKE_HOME/.agents/skills/local-owned" ] ||
  fail "local-owned skill directory was modified or removed"
[ -f "$FAKE_HOME/.agents/skills/local-owned/SKILL.md" ] ||
  fail "local-owned skill was modified or removed"
[ -L "$FAKE_HOME/.agents/skills/custom" ] ||
  fail "user-owned cross-client skill link was removed"
[ "$(readlink "$FAKE_HOME/.agents/skills/custom")" = \
  "$FAKE_HOME/.claude/skills/custom" ] ||
  fail "user-owned cross-client skill link was changed"

# OS-specific skills are ignored in .chezmoiignore and filtered again in the
# template; the linked list must match the skills deployed on this OS.
deployed_skills="$("$CHEZMOI_BIN" -S "$REPO_ROOT/home" managed --include=dirs --exclude=remove |
  sed -n 's|^\.claude/skills/\([^/]*\)$|\1|p' | sort)"
linked_skills="$(sed -n '/^skills=(/,/^)/s/^  "\(.*\)"$/\1/p' "$RENDERED" | sort)"
[ -n "$linked_skills" ] && [ "$linked_skills" = "$deployed_skills" ] ||
  fail "linked skills differ from deployed skills: linked=[${linked_skills//$'\n'/ }] deployed=[${deployed_skills//$'\n'/ }]"

[ ! -e "$FAKE_HOME/.agents/skills/stale-managed" ] &&
  [ ! -L "$FAKE_HOME/.agents/skills/stale-managed" ] ||
  fail "stale managed agent skill link was not pruned"
[ -f "$FAKE_HOME/.agents/skills/.codex-claude-managed-skills" ] ||
  fail "managed skill ownership manifest was not written"
grep -qx 'my-pr' "$FAKE_HOME/.agents/skills/.codex-claude-managed-skills" ||
  fail "managed skill ownership manifest lacks my-pr"
if grep -qx 'stale-managed' "$FAKE_HOME/.agents/skills/.codex-claude-managed-skills"; then
  fail "managed skill ownership manifest retained a stale skill"
fi

# Verify the migration against an isolated destination containing pre-existing
# skills and files that neither the old nor the new source manages.
CONFIG="$TMP_DIR/chezmoi.toml"
touch "$CONFIG"
chezmoi_test() {
  HOME="$FAKE_HOME" XDG_CACHE_HOME="$TMP_DIR/cache" "$CHEZMOI_BIN" \
    -c "$CONFIG" --persistent-state "$TMP_DIR/state.boltdb" -S "$REPO_ROOT" -D "$FAKE_HOME" "$@"
}

workspace="$FAKE_HOME/.claude-code-viewer/custom-agents/workspaces/orchestrator"
[[ -z "$(chezmoi_test managed --include=files,symlinks | sed -n '/^\.claude-code-viewer/p')" ]] ||
  fail "managed Homeport targets appeared without a workspace"

mkdir -p "$workspace/.claude" "$workspace/.agents" "$FAKE_HOME/.claude/skills/my-decision-note"
chmod 700 "$FAKE_HOME/.claude-code-viewer"
printf 'local settings\n' >"$workspace/.claude/settings.json"
printf 'local hooks\n' >"$workspace/.agents/hooks.json"
printf 'local extra\n' >"$FAKE_HOME/.claude/skills/my-decision-note/local.txt"

for skill in my-bulk-read my-decision-note my-mock my-release-note my-skill-creator my-update-models; do
  mkdir -p "$FAKE_HOME/.claude/skills/$skill"
  printf 'old skill\n' >"$FAKE_HOME/.claude/skills/$skill/SKILL.md"
  ln -s "$FAKE_HOME/.claude/skills/$skill" "$FAKE_HOME/.agents/skills/$skill"
  printf '%s\n' "$skill" >>"$FAKE_HOME/.agents/skills/.codex-claude-managed-skills"
done

shared_writing="$FAKE_HOME/.local/share/homeport-writing"
# Install the new copy before removing the old one, as in the README.
managed_homeport="$(chezmoi_test managed --include=files,symlinks | sed -n '/^\.claude-code-viewer/p' | sort)"
expected_homeport="$(printf '%s\n%s\n' \
  '.claude-code-viewer/custom-agents/workspaces/orchestrator/.agents/skills/my-decision-note/SKILL.md' \
  '.claude-code-viewer/custom-agents/workspaces/orchestrator/.claude/skills/my-decision-note')"
[[ "$managed_homeport" == "$expected_homeport" ]] ||
  fail "unexpected managed Homeport targets: [${managed_homeport//$'\n'/ }]"

if [[ "$OSTYPE" == darwin* ]]; then
  managed_all="$(chezmoi_test managed --include=files,symlinks,dirs)"
  linux_only="$(printf '%s\n' "$managed_all" |
    grep -E '^(\.config/systemd|\.claude/scripts/ccv-statusline-proxy\.sh|\.config/ccv-preview|\.local/bin/prune-old-worktrees)(/|$)' || true)"
  [[ -z "$linux_only" ]] ||
    fail "Linux-only targets appeared on macOS: [${linux_only//$'\n'/ }]"
fi

chezmoi_test apply --parent-dirs "$shared_writing" \
  "$workspace/.agents/skills/my-decision-note" "$workspace/.claude/skills/my-decision-note"
[[ "$(ls -ld "$FAKE_HOME/.claude-code-viewer" | cut -c1-10)" == 'drwx------' ]] ||
  fail "chezmoi apply widened permissions on .claude-code-viewer"
[[ -f "$FAKE_HOME/.claude/skills/my-decision-note/SKILL.md" ]] ||
  fail "the old skill disappeared during the workspace-only apply"
cmp "$workspace/.agents/skills/my-decision-note/SKILL.md" \
  "$workspace/.claude/skills/my-decision-note/SKILL.md"

chezmoi_test apply "$FAKE_HOME/.claude/skills"
HOME="$FAKE_HOME" "$RENDERED" >>"$TMP_DIR/rendered-output" 2>&1

[[ -L "$FAKE_HOME/.agents/skills/my-visual" ]] || fail "the new visual skill was not linked"
[[ -L "$FAKE_HOME/.agents/skills/my-design" ]] || fail "the new design skill was not linked"
[[ -L "$FAKE_HOME/.agents/skills/my-diagram" ]] || fail "the new diagram skill was not linked"
[[ -L "$FAKE_HOME/.agents/skills/my-explain" ]] || fail "the new explain skill was not linked"
[[ -L "$FAKE_HOME/.agents/skills/my-report" ]] || fail "the new report skill was not linked"
[[ "$(cat "$FAKE_HOME/.claude/skills/my-decision-note/local.txt")" == 'local extra' ]] ||
  fail "migration removed a file outside chezmoi management in an old skill directory"
[[ "$(cat "$workspace/.claude/settings.json")" == 'local settings' ]] ||
  fail "migration changed the Homeport Claude settings"
[[ "$(cat "$workspace/.agents/hooks.json")" == 'local hooks' ]] ||
  fail "migration changed the Homeport Antigravity hooks"
[[ -f "$shared_writing/references/design-principles.md" ]] ||
  fail "the shared writing resources were not installed"

for skill in my-bulk-read my-decision-note my-mock my-release-note my-skill-creator my-update-models; do
  [[ ! -e "$FAKE_HOME/.claude/skills/$skill/SKILL.md" ]] || fail "old global skill remains: $skill"
  [[ ! -L "$FAKE_HOME/.agents/skills/$skill" ]] || fail "old global skill link remains: $skill"
done

[[ -L "$workspace/.claude/skills/my-decision-note" ]] ||
  fail "the Homeport workspace link did not survive migration"
cmp "$workspace/.agents/skills/my-decision-note/SKILL.md" \
  "$workspace/.claude/skills/my-decision-note/SKILL.md"

for skill in my-skill-creator my-update-models; do
  cmp "$REPO_ROOT/.agents/skills/$skill/SKILL.md" "$REPO_ROOT/.claude/skills/$skill/SKILL.md"
done

echo "test-codex-skills-link: OK"
