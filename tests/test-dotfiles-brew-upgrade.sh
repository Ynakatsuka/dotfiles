#!/usr/bin/env bash

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO_ROOT/home/dot_local/bin/executable_dotfiles-brew-upgrade"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "$TMP_DIR/bin"

cat >"$TMP_DIR/bin/brew" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >>"$BREW_TEST_CALLS"

case "$*" in
  "outdated --cask --quiet")
    read -r -a casks <<<"${BREW_TEST_OUTDATED_CASKS:-google-chrome docker-desktop}"
    printf '%s\n' "${casks[@]}"
    ;;
esac
EOF
chmod +x "$TMP_DIR/bin/brew"

export BREW_TEST_CALLS="$TMP_DIR/brew-calls"
export PATH="$TMP_DIR/bin:/usr/bin:/bin"

assert_called() {
  local expected=$1
  grep -Fxq "$expected" "$BREW_TEST_CALLS" || {
    echo "FAIL: expected call was not made: $expected" >&2
    exit 1
  }
}

assert_not_called() {
  local unexpected=$1
  if grep -Fxq "$unexpected" "$BREW_TEST_CALLS"; then
    echo "FAIL: unexpected call was made: $unexpected" >&2
    exit 1
  fi
}

# Chrome is left to its in-app updater; other outdated casks are upgraded.
: >"$BREW_TEST_CALLS"
bash "$SCRIPT"

assert_called "upgrade --cask docker-desktop"
assert_not_called "upgrade --cask google-chrome"
assert_not_called "upgrade --cask google-chrome docker-desktop"

# --skip-casks still upgrades formulae and never touches a cask.
: >"$BREW_TEST_CALLS"
bash "$SCRIPT" --skip-casks

assert_called "upgrade --formula"
if grep -Fq -- '--cask' "$BREW_TEST_CALLS"; then
  echo "FAIL: --skip-casks still ran a cask command" >&2
  exit 1
fi

# A mistyped option must not fall back to upgrading casks.
: >"$BREW_TEST_CALLS"
if bash "$SCRIPT" --skip-cask 2>/dev/null; then
  echo "FAIL: an unknown option was accepted" >&2
  exit 1
fi
[ ! -s "$BREW_TEST_CALLS" ]

echo "test-dotfiles-brew-upgrade: OK"
