#!/usr/bin/env bash
# Exercise the Linux dotfiles and NVIDIA container modules and the age key script in a temporary HOME.
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT
OUTPUT="$TEST_DIR/output"
CALLS="$TEST_DIR/calls"
MODULES="$TEST_DIR/repo/bootstrap/linux/modules"
CHEZMOI_BIN="$(command -v chezmoi)"

fail() {
  printf 'test-bootstrap-dotfiles: %s\n' "$1" >&2
  [ ! -f "$OUTPUT" ] || sed -n '1,40p' "$OUTPUT" >&2
  exit 1
}

mkdir -p "$MODULES" "$TEST_DIR/repo/bootstrap/lib" "$TEST_DIR/bin" "$TEST_DIR/etc"
cp "$ROOT_DIR/bootstrap/lib/common.sh" "$TEST_DIR/repo/bootstrap/lib/"
cp "$ROOT_DIR/bootstrap/linux/modules/40_dotfiles.sh" "$MODULES/"
sed -e "s#^KEYRING=.*#KEYRING=$TEST_DIR/etc/keyring.gpg#" \
  -e "s#^SOURCES_LIST=.*#SOURCES_LIST=$TEST_DIR/etc/sources.list#" \
  "$ROOT_DIR/bootstrap/linux/modules/25_nvidia_container.sh" >"$MODULES/25_nvidia_container.sh"
cat >>"$TEST_DIR/repo/bootstrap/lib/common.sh" <<'EOS'

require_ubuntu() { return 0; }
confirm() { case "$1" in *chezmoi*) return 0 ;; *) return 1 ;; esac; }
install_chezmoi_official() { run ln -s "$TEST_DIR/bin/fake-chezmoi" "$HOME/.local/bin/chezmoi"; }
EOS
cat >"$TEST_DIR/bin/fake-chezmoi" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$CALLS"
EOS
chmod +x "$TEST_DIR/bin/fake-chezmoi"

export TEST_DIR CALLS
export PATH="$TEST_DIR/bin:/usr/bin:/bin"
export HOME="$TEST_DIR/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share" XDG_CACHE_HOME="$HOME/.cache"
mkdir -p "$HOME/.local/bin"
source_dir="$HOME/ghq/github.com/Ynakatsuka/dotfiles"
expected_https="-S $source_dir init --apply https://github.com/Ynakatsuka/dotfiles.git"
expected_ssh="-S $source_dir init --apply git@github.com:Ynakatsuka/dotfiles.git"

# --- 40_dotfiles.sh: apply runs whether or not chezmoi was already installed ---
bash "$MODULES/40_dotfiles.sh" --dry-run </dev/null >"$OUTPUT" 2>&1 || fail 'dry-run failed'
grep -Fq "[DRY-RUN] $HOME/.local/bin/chezmoi $expected_https" "$OUTPUT" || fail 'dry-run did not plan the apply'
bash "$MODULES/40_dotfiles.sh" --dry-run <<<y >"$OUTPUT" 2>&1 || fail 'dry-run failed with SSH'
grep -Fq "[DRY-RUN] $HOME/.local/bin/chezmoi $expected_ssh" "$OUTPUT" || fail 'dry-run did not plan the SSH remote'
[ ! -e "$CALLS" ] && [ ! -e "$HOME/.local/bin/chezmoi" ] || fail 'dry-run changed the host'

for state in missing installed; do
  : >"$CALLS"
  bash "$MODULES/40_dotfiles.sh" </dev/null >"$OUTPUT" 2>&1 || fail "module failed with chezmoi $state"
  [ "$(<"$CALLS")" = "$expected_https" ] || fail "dotfiles were not applied with chezmoi $state"
done

# --- 40_dotfiles.sh: only an explicit yes selects SSH ---
for answer in y Y n ''; do
  : >"$CALLS"
  case "$answer" in [yY]) expected="$expected_ssh" ;; *) expected="$expected_https" ;; esac
  bash "$MODULES/40_dotfiles.sh" <<<"$answer" >"$OUTPUT" 2>&1 || fail "module failed with answer '$answer'"
  [ "$(<"$CALLS")" = "$expected" ] || fail "answer '$answer' selected the wrong remote"
done

# The module relies on init leaving an existing checkout alone and not contacting the remote.
mkdir -p "$source_dir"
git init -q "$source_dir"
printf 'local edit\n' >"$source_dir/dot_example"
"$CHEZMOI_BIN" -S "$source_dir" init --apply "$TEST_DIR/missing-remote.git" >"$OUTPUT" 2>&1 ||
  fail 'chezmoi init --apply failed for an existing source'
[ "$(<"$HOME/.example")" = 'local edit' ] || fail 'the existing source was not applied'

# --- 25_nvidia_container.sh: a failed download leaves no file behind ---
cat >"$TEST_DIR/bin/curl" <<'EOS'
#!/usr/bin/env bash
[ -z "${CURL_FAILS:-}" ] || { printf 'partial'; exit 22; }
printf 'deb https://example.invalid/stable /\n'
EOS
cat >"$TEST_DIR/bin/gpg" <<'EOS'
#!/usr/bin/env bash
cat
EOS
cat >"$TEST_DIR/bin/sudo" <<'EOS'
#!/usr/bin/env bash
[ "$1" = apt ] || [ "$1" = apt-get ] || exec "$@"
EOS
cat >"$TEST_DIR/bin/apt-get" <<'EOS'
#!/usr/bin/env bash
exit 0
EOS
chmod +x "$TEST_DIR/bin/"*
mkdir "$TEST_DIR/tmp"
export TMPDIR="$TEST_DIR/tmp"

if CURL_FAILS=1 bash "$MODULES/25_nvidia_container.sh" >"$OUTPUT" 2>&1; then fail 'module ignored a failed keyring download'; fi
[ -z "$(ls -A "$TEST_DIR/etc")" ] || fail 'a failed download left a keyring'
touch "$TEST_DIR/etc/keyring.gpg"
if CURL_FAILS=1 bash "$MODULES/25_nvidia_container.sh" >"$OUTPUT" 2>&1; then fail 'module ignored a failed source list download'; fi
[ ! -e "$TEST_DIR/etc/sources.list" ] || fail 'a failed download left a source list'
bash "$MODULES/25_nvidia_container.sh" >"$OUTPUT" 2>&1 || fail 'module failed'
[ "$(<"$TEST_DIR/etc/sources.list")" = "deb [signed-by=$TEST_DIR/etc/keyring.gpg] https://example.invalid/stable /" ] ||
  fail 'source list was not rewritten'
[ -z "$(ls -A "$TMPDIR")" ] || fail 'temporary files were left behind'

# --- run_once_before_decrypt-age-key.sh: runs again once age is installed ---
# A stub template replaces the age lookup so the result does not depend on the host.
age_source="$TEST_DIR/age-source"
mkdir -p "$age_source/.chezmoitemplates"
cp "$ROOT_DIR/home/run_once_before_decrypt-age-key.sh.tmpl" "$age_source/"
printf 'encrypted\n' >"$age_source/.age-key.age"
printf '%s' '{{ $age := joinPath .chezmoi.homeDir "age" }}{{ if stat $age }}{{ $age }}{{ end }}' \
  >"$age_source/.chezmoitemplates/age-command.tmpl"
"$CHEZMOI_BIN" -S "$age_source" apply >"$OUTPUT" 2>&1 || fail 'apply failed without age'
grep -Fq 'age 1.3.0 or later not found' "$OUTPUT" || fail 'missing age was not reported'
cat >"$HOME/age" <<'EOS'
#!/usr/bin/env bash
[ "$1 $2" = '-d -o' ] && printf 'decrypted\n' >"$3"
EOS
chmod +x "$HOME/age"
"$CHEZMOI_BIN" -S "$age_source" apply >"$OUTPUT" 2>&1 || fail 'apply failed with age'
[ "$(cat "$HOME/.config/chezmoi/key.txt" 2>/dev/null)" = decrypted ] || fail 'the key was not decrypted after installing age'

printf 'test-bootstrap-dotfiles: OK\n'
