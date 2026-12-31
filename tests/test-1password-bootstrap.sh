#!/usr/bin/env bash
# Exercise the apt package sets, the 1Password installer, and Linux bootstrap routing without host changes.
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BASH_BIN=$BASH
TEST_DIR="$(mktemp -d)"
cleanup() {
  local result=$?
  if [ "$result" -ne 0 ] && [ -f "$TEST_DIR/output" ]; then
    sed -n '1,100p' "$TEST_DIR/output" >&2
  fi
  rm -rf "$TEST_DIR"
  exit "$result"
}
trap cleanup EXIT
REPO_DIR="$TEST_DIR/repo"
BIN_DIR="$TEST_DIR/bin"
MODULE_DIR="$REPO_DIR/bootstrap/linux/modules"
INSTALLER="$MODULE_DIR/15_1password.sh"
MAIN="$REPO_DIR/bootstrap/linux/main.sh"
TEST_CALLS="$TEST_DIR/calls"
TEST_OUTPUT="$TEST_DIR/output"

mkdir -p "$BIN_DIR" "$TEST_DIR/tmp" "$TEST_DIR/apt/sources.list.d" "$REPO_DIR/bootstrap/lib" "$MODULE_DIR"
cp "$ROOT_DIR/bootstrap/lib/common.sh" "$REPO_DIR/bootstrap/lib/common.sh"
sed "s#^APT_DIR=.*#APT_DIR=$TEST_DIR/apt#" "$ROOT_DIR/bootstrap/lib/apt.sh" >"$REPO_DIR/bootstrap/lib/apt.sh"
cp -R "$ROOT_DIR/bootstrap/linux/packages" "$REPO_DIR/bootstrap/linux/packages"
cp "$ROOT_DIR/bootstrap/linux/modules/15_1password.sh" "$INSTALLER"
cp "$ROOT_DIR/bootstrap/linux/main.sh" "$MAIN"
cat >>"$REPO_DIR/bootstrap/lib/common.sh" <<'EOF'

require_ubuntu() { return 0; }
require_ubuntu_2204() { return 0; }
has_nvidia_gpu() { return 1; }
confirm() { return 1; }
run_mise_install() { printf 'run_mise_install\n' >>"$TEST_CALLS"; }
EOF

cat >"$BIN_DIR/dpkg" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "${TEST_ARCH:-amd64}"
EOF
cat >"$BIN_DIR/dpkg-query" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'install ok installed\n'
[ "${TEST_INSTALLED:-0}" = 1 ]
EOF
cat >"$BIN_DIR/mise" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [ "$1" = --version ]; then
  printf '%s linux-x64 (2026-12-28)\n' "${TEST_MISE_VERSION:-2026.12.21}"
  exit 0
fi
name="$(basename "$MISE_GLOBAL_CONFIG_FILE" .toml)"
printf 'mise %s %s\n' "$name" "$*" >>"$TEST_CALLS"
case " $* " in *' --dry-run '*) exit 0 ;; esac
[ "${TEST_FAIL:-}" != key ] || exit 1
touch "$TEST_DIR/apt/sources.list.d/mise-$name.sources"
[ "${TEST_FAIL:-}" != install ]
EOF
cat >"$BIN_DIR/sudo" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
{
  printf 'sudo'
  printf ' %s' "$@"
  printf '\n'
} >>"$TEST_CALLS"
# BSD mv has no --backup, so rename with the last two arguments only.
case "$1" in
  mv)
    [ "${*: -2:1}" != "${TEST_FAIL_MV:-}" ] || exit 1
    exec mv "${@: -2}"
    ;;
  rm) exec "$@" ;;
  *) exit 64 ;;
esac
EOF
cat >"$BIN_DIR/apt-get" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
exit 64
EOF
cat >"$BIN_DIR/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case " $* " in
  *' extension list '*) printf 'dlvhdr/gh-dash\n' ;;
  *) exit 64 ;;
esac
EOF
chmod +x "$BIN_DIR/"*

for module in 00_base 05_expressvpn 20_docker 10_gpu_nvidia 30_clis 40_dotfiles 99_cleanup; do
  cat >"$MODULE_DIR/$module.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
{
  printf '%s' "${0##*/}"
  printf ' %s' "$@"
  printf '\n'
} >>"$TEST_CALLS"
EOF
  chmod +x "$MODULE_DIR/$module.sh"
done

export TEST_DIR TEST_CALLS TEST_ARCH=amd64 TEST_INSTALLED=0
export PATH="$BIN_DIR:/usr/bin:/bin"
export TMPDIR="$TEST_DIR/tmp"
: >"$TEST_CALLS"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

assert_contains() {
  grep -Fq -- "$2" "$1" || fail "missing '$2' in $1"
}

assert_not_contains() {
  if grep -Fq -- "$2" "$1"; then
    fail "unexpected '$2' in $1"
  fi
}

assert_no_calls() {
  [ ! -s "$TEST_CALLS" ] || fail 'unexpected calls were logged'
}

sources() {
  (cd "$TEST_DIR/apt/sources.list.d" && printf '%s ' *)
}

assert_sources() {
  [ "$(sources)" = "$1 " ] || fail "expected sources '$1', found '$(sources)'"
}

run_installer() {
  "$BASH_BIN" "$INSTALLER" "$@" >"$TEST_OUTPUT" 2>&1
}

: >"$TEST_CALLS"
run_installer --dry-run
assert_contains "$TEST_CALLS" 'mise 1password bootstrap packages apply --dry-run'
assert_not_contains "$TEST_CALLS" 'sudo'

: >"$TEST_CALLS"
if run_installer --unknown; then fail 'installer accepted an unknown option'; fi
assert_no_calls

: >"$TEST_CALLS"
TEST_ARCH=arm64 TEST_INSTALLED=1
export TEST_ARCH TEST_INSTALLED
if run_installer; then fail 'installer accepted arm64'; fi
assert_contains "$TEST_OUTPUT" "requires amd64 (detected: arm64)"
assert_no_calls

: >"$TEST_CALLS"
TEST_ARCH=amd64 TEST_INSTALLED=1
export TEST_ARCH TEST_INSTALLED
run_installer
assert_no_calls

# The package registers its own source, so the one mise wrote must not stay.
TEST_INSTALLED=0
export TEST_INSTALLED
APT_SOURCES="$TEST_DIR/apt/sources.list.d"
run_installer
assert_contains "$TEST_CALLS" 'mise 1password bootstrap packages apply'
assert_contains "$TEST_OUTPUT" 'did not register its own APT source'
assert_sources 'mise-1password.sources'
printf 'Types: deb\nURIs: https://downloads.1password.com/linux/debian/amd64\n' >"$APT_SOURCES/1password.sources"
TEST_INSTALLED=1 run_installer
assert_sources '1password.sources'

rm "$APT_SOURCES/1password.sources"

# --- An earlier source for the same repository makes apt-get update fail, so it is replaced ---
run_apt() {
  : >"$TEST_CALLS"
  # shellcheck disable=SC2016
  "$BASH_BIN" -c 'set -euo pipefail; . "$1/common.sh"; . "$1/apt.sh"; shift; [ "$1" != --dry-run ] || { enable_dry_run; shift; }; apply_apt_packages "$1"' \
    _ "$REPO_DIR/bootstrap/lib" "$@" >"$TEST_OUTPUT" 2>&1
}
reset_sources() {
  rm -f "$APT_SOURCES"/*
  printf 'deb https://example.invalid/other jammy main\n' >"$APT_SOURCES/other.list"
  printf '%s\n' "$1" >"$APT_SOURCES/$2"
}

docker_line='deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu jammy stable'
reset_sources "$docker_line" docker.list
run_apt --dry-run docker
assert_sources 'docker.list other.list'
run_apt docker
assert_sources 'docker.list.disabled mise-docker.sources other.list'
run_apt docker
assert_sources 'docker.list.disabled mise-docker.sources other.list'

# shellcheck disable=SC2016
reset_sources 'deb https://nvidia.github.io/libnvidia-container/stable/deb/$(ARCH) /' nvidia-container-toolkit.list
run_apt nvidia-container
assert_sources 'mise-nvidia-container.sources nvidia-container-toolkit.list.disabled other.list'

reset_sources $'Types: deb\nURIs:\n https://download.docker.com/linux/ubuntu/\nSuites: jammy' docker.sources
run_apt docker
assert_sources 'docker.sources.disabled mise-docker.sources other.list'

# Without the new source the old one comes back; with it, the old one would conflict.
reset_sources "$docker_line" docker.list
if TEST_FAIL=key run_apt docker; then fail 'a failed source was ignored'; fi
assert_sources 'docker.list other.list'
if TEST_FAIL=install run_apt docker; then fail 'a failed install was ignored'; fi
assert_sources 'docker.list.disabled mise-docker.sources other.list'

# A failed rename puts back the files renamed before it.
reset_sources "$docker_line" a.list
printf '%s\n' "$docker_line" >"$APT_SOURCES/b.list"
if TEST_FAIL_MV="$APT_SOURCES/b.list" run_apt docker; then fail 'a failed rename was ignored'; fi
assert_sources 'a.list b.list other.list'

for mixed in \
  "$docker_line"$'\ndeb https://example.invalid/mixed jammy main' \
  'URIs: https://download.docker.com/linux/ubuntu https://example.invalid/mixed' \
  $'URIs: https://download.docker.com/linux/ubuntu\n https://example.invalid/mixed\nSuites: jammy'; do
  reset_sources "$mixed" docker.sources
  if run_apt docker; then fail 'a file with another repository was replaced'; fi
  assert_sources 'docker.sources other.list'
  assert_no_calls
done
reset_sources "# $docker_line" docker.list
run_apt docker
assert_sources 'docker.list mise-docker.sources other.list'

# The existing Linux orchestrator expands empty arrays under nounset, which
# requires Bash 4.4+. macOS ships Bash 3.2; installer cases still run there.
if [ "${BASH_VERSINFO[0]}" -lt 4 ] ||
  { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -lt 4 ]; }; then
  printf 'test-1password-bootstrap: installer OK (routing requires Bash 4.4+)\n'
  exit 0
fi

cat >"$INSTALLER" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
{
  printf '%s' "${0##*/}"
  printf ' %s' "$@"
  printf '\n'
} >>"$TEST_CALLS"
EOF
chmod +x "$INSTALLER"

run_main() {
  : >"$TEST_CALLS"
  "$BASH_BIN" "$MAIN" "$@" >"$TEST_OUTPUT" 2>&1
}

run_main --plan full --dry-run
assert_contains "$TEST_CALLS" '15_1password.sh --dry-run'
run_main --plan standard --dry-run
assert_not_contains "$TEST_CALLS" '15_1password.sh'
run_main --plan minimal --dry-run
assert_not_contains "$TEST_CALLS" '15_1password.sh'
run_main --with-1password --dry-run
assert_contains "$TEST_CALLS" '15_1password.sh --dry-run'

if run_main --user-only --with-1password; then fail 'user-only accepted --with-1password'; fi
assert_no_calls
if run_main --plan standard --with-1password; then fail 'standard plan accepted --with-1password'; fi
assert_no_calls
run_main --with-nvidia-container --dry-run
assert_contains "$TEST_CALLS" 'mise nvidia-container bootstrap packages apply --dry-run'
run_main --plan full --dry-run
assert_not_contains "$TEST_CALLS" 'mise nvidia-container'
if TEST_MISE_VERSION=2026.11.15 run_main --plan full; then fail 'an old mise was accepted'; fi
assert_contains "$TEST_OUTPUT" 'mise 2026.11.16 or later is required'
assert_no_calls
for option in --with-gpu --with-expressvpn --with-docker --with-nvidia-container --with-cleanup; do
  if run_main --plan minimal "$option"; then fail "minimal plan accepted $option"; fi
  assert_contains "$TEST_OUTPUT" "$option requires sudo"
  assert_no_calls
done

printf 'test-1password-bootstrap: OK\n'
