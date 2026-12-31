#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd -P)
runner="$repo_root/tests/test.sh"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/test-runner.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT

list=$(bash "$runner" --list)
grep -Fxq 'test-runner' <<<"$list" || {
  echo 'test-runner: self test is unregistered' >&2
  exit 1
}
grep -Fxq 'my-japanese-editor' <<<"$list" || {
  echo 'test-runner: Python test is unregistered' >&2
  exit 1
}

if bash "$runner" missing-test >"$test_dir/unknown.log" 2>&1; then
  echo 'test-runner: unknown test was accepted' >&2
  exit 1
fi
grep -Fq 'unknown test: missing-test' "$test_dir/unknown.log"

mkdir "$test_dir/bin"
ln -s "$(command -v bash)" "$test_dir/bin/bash"
if PATH="$test_dir/bin" /bin/bash "$runner" test-session-resume >"$test_dir/missing.log" 2>&1; then
  echo 'test-runner: missing tool was accepted' >&2
  exit 1
fi
grep -Fq 'test-session-resume requires missing tool: python3' "$test_dir/missing.log"
grep -Fq 'test-session-resume requires missing tool: zsh' "$test_dir/missing.log"
[ ! -e "$test_dir/bin/python3" ]

output=$(bash "$runner" test-dotfiles-brew-upgrade)
grep -Fq 'PASS test-dotfiles-brew-upgrade' <<<"$output"
grep -Fq 'test.sh: 1 passed, 0 failed, 0 skipped' <<<"$output"

# Exercise both installations without consulting the host's mise configuration.
resolver="$repo_root/tests/resolve-chezmoi.sh"
direct="$test_dir/direct tools"
shims="$test_dir/custom-shims"
mkdir -p "$direct" "$shims" "$test_dir/system" "$test_dir/mise/shims"
ln -s "$(command -v readlink)" "$test_dir/system/readlink"
printf '#!/bin/bash\nexit 0\n' >"$direct/chezmoi"
cat >"$test_dir/bin/mise" <<'EOF'
#!/bin/bash
[[ "$#" -eq 2 && "$1" == which && "$2" == chezmoi ]] || exit 1
printf '%s\n' "${BASH_SOURCE[0]%/*}/../direct tools/chezmoi"
EOF
chmod +x "$direct/chezmoi" "$test_dir/bin/mise"
ln -s "$test_dir/bin/mise" "$shims/chezmoi"
ln -s ../../bin/mise "$test_dir/mise/shims/chezmoi"

[[ "$(PATH="$direct" /bin/bash "$resolver")" == "$direct/chezmoi" ]]
[[ "$(PATH="$shims:$test_dir/system" /bin/bash "$resolver")" == "$test_dir/bin/../direct tools/chezmoi" ]]
[[ "$(PATH="$test_dir/mise/shims:$test_dir/system" /bin/bash "$resolver")" == "$test_dir/mise/shims/../../bin/../direct tools/chezmoi" ]]

check_resolver_error() {
  if PATH="$1" /bin/bash "$resolver" >"$test_dir/resolve.out" 2>"$test_dir/resolve.err"; then
    echo "test-runner: resolver accepted invalid PATH: $1" >&2
    exit 1
  fi
  [[ ! -s "$test_dir/resolve.out" ]]
  grep -Fq "$2" "$test_dir/resolve.err"
}
check_resolver_error "$test_dir/bin" 'chezmoi was not found on PATH'
rm "$test_dir/mise/shims/chezmoi"
printf '#!/bin/bash\nexec mise "$@"\n' >"$test_dir/mise/shims/chezmoi"
chmod +x "$test_dir/mise/shims/chezmoi"
check_resolver_error "$test_dir/mise/shims" 'mise was not found on PATH'
chmod -x "$direct/chezmoi"
check_resolver_error "$shims:$test_dir/system" 'expected an absolute path to an executable file'
printf '#!/bin/bash\necho "simulated mise error" >&2\nexit 1\n' >"$test_dir/bin/mise"
check_resolver_error "$shims:$test_dir/system" 'mise which chezmoi failed'
grep -Fq 'simulated mise error' "$test_dir/resolve.err"

echo 'test-runner: OK'
