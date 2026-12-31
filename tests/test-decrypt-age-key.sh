#!/usr/bin/env bash
# Apply the age key script with chezmoi and an age stub in a temporary HOME.
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/test-decrypt-age-key.XXXXXX")
trap 'rm -rf -- "$test_dir"' EXIT
# chezmoi prints cleaned paths, but TMPDIR ends with a slash on macOS.
test_dir=$(cd "$test_dir" && pwd -P)
chezmoi_bin=$(bash "$repo_root/tests/resolve-chezmoi.sh")
source_dir="$test_dir/source"
output="$test_dir/output"

fail() {
  echo "test-decrypt-age-key: $*" >&2
  sed -n '1,35p' "$output" >&2
  exit 1
}

mkdir -p "$source_dir/.chezmoitemplates" "$test_dir/home"
export HOME="$test_dir/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share" XDG_CACHE_HOME="$HOME/.cache"
key_dir="$HOME/.config/chezmoi"
key="$key_dir/key.txt"

cp "$repo_root/home/run_once_before_decrypt-age-key.sh.tmpl" "$source_dir/"
printf 'encrypted\n' >"$source_dir/.age-key.age"
printf 'deployed\n' >"$source_dir/dot_example"
# Replace the age lookup so the result does not depend on the host.
printf '%s' '{{ joinPath .chezmoi.homeDir "age" }}' >"$source_dir/.chezmoitemplates/age-command.tmpl"
cat >"$HOME/age" <<'STUB'
#!/usr/bin/env bash
[[ "$1 $2" == '-d -o' ]] || exit 8
printf 'call\n' >>"$HOME/age-calls"
if [[ -e "$HOME/age-fails" ]]; then
  printf 'partial' >"$3"
  echo 'simulated age failure' >&2
  exit 1
fi
printf 'decrypted by %s\n' "$4" >"$3"
STUB
chmod +x "$HOME/age"

apply() {
  "$chezmoi_bin" -S "$source_dir" apply >"$output" 2>&1
}

age_calls() {
  wc -l <"$HOME/age-calls" | tr -d ' '
}

# A failure is reported, leaves no key, and stops the apply. It repeats until it succeeds.
touch "$HOME/age-fails"
for attempt in 1 2; do
  if apply; then fail "apply $attempt succeeded although age failed"; fi
  grep -Fq "[ERROR] Could not decrypt $source_dir/.age-key.age" "$output" || fail "apply $attempt did not report the failure"
  if grep -Fq 'Age key cached' "$output"; then fail "apply $attempt reported success"; fi
  [[ -z "$(find "$key_dir" -name 'key.txt*')" ]] || fail "apply $attempt left a key file"
  [[ "$(age_calls)" == "$attempt" ]] || fail "apply $attempt did not run age"
  [[ ! -e "$HOME/.example" ]] || fail "apply $attempt continued after the failure"
done

# The next apply decrypts the key without any other change.
rm "$HOME/age-fails"
apply || fail 'apply failed after age recovered'
grep -Fq "[INFO] Age key cached at $key" "$output" || fail 'success was not reported'
[[ "$(<"$key")" == "decrypted by $source_dir/.age-key.age" ]] || fail 'the key was not decrypted'
[[ -n "$(find "$key" -perm 600)" ]] || fail 'the key mode is not 600'
[[ "$(find "$key_dir" -name 'key.txt*')" == "$key" ]] || fail 'a temporary key file was left behind'
[[ "$(<"$HOME/.example")" == deployed ]] || fail 'the dotfiles were not applied'

# chezmoi does not repeat a success, and the script keeps an existing key.
apply || fail 'apply failed with an existing key'
printf '# new content makes chezmoi run the script again\n' >>"$source_dir/run_once_before_decrypt-age-key.sh.tmpl"
printf 'existing\n' >"$key"
apply || fail 'the script failed with an existing key'
[[ "$(<"$key")" == existing && "$(age_calls)" == 3 ]] || fail 'an existing key was decrypted again'

echo 'test-decrypt-age-key: OK'
