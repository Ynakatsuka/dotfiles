#!/usr/bin/env bash
# Exercise the Linux dotfiles module and the age key script in a temporary HOME.
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT
OUTPUT="$TEST_DIR/output"
CALLS="$TEST_DIR/calls"
MODULES="$TEST_DIR/repo/bootstrap/linux/modules"
CHEZMOI_BIN="$(bash "$ROOT_DIR/tests/resolve-chezmoi.sh")"

fail() {
  printf 'test-bootstrap-dotfiles: %s\n' "$1" >&2
  [ ! -f "$OUTPUT" ] || sed -n '1,40p' "$OUTPUT" >&2
  exit 1
}

mkdir -p "$MODULES" "$TEST_DIR/repo/bootstrap/lib" "$TEST_DIR/bin" "$TEST_DIR/tools"
cp "$ROOT_DIR/bootstrap/lib/common.sh" "$TEST_DIR/repo/bootstrap/lib/"
cp "$ROOT_DIR/bootstrap/linux/modules/40_dotfiles.sh" "$MODULES/"
cat >>"$TEST_DIR/repo/bootstrap/lib/common.sh" <<'EOS'

require_ubuntu() { return 0; }
confirm() { case "$1" in *chezmoi*) return 0 ;; *) [ -n "${TEST_PENDING:-}" ] ;; esac; }
EOS
cat >"$TEST_DIR/bin/chezmoi" <<'EOS'
#!/usr/bin/env bash
printf 'stale chezmoi %s\n' "$*" >>"$CALLS"
EOS
cat >"$TEST_DIR/tools/chezmoi" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$CALLS"
EOS
# chezmoi and jq count as installed once `mise install` ran for them.
cat >"$TEST_DIR/bin/mise" <<'EOS'
#!/usr/bin/env bash
[ "$MISE_GLOBAL_CONFIG_FILE" = "$TEST_DIR/repo/home/private_dot_config/mise/config.toml" ] || exit 64
case "$1" in
  where) [ -e "$TEST_DIR/installed-$2" ] ;;
  install) touch "$TEST_DIR/installed-$2" ;;
  bin-paths) [ -e "$TEST_DIR/installed-chezmoi" ] && [ -e "$TEST_DIR/installed-jq" ] && printf '%s\n' "$TEST_DIR/tools" ;;
  bootstrap)
    # Everything counts as applied unless TEST_PENDING is set; then applying fails too.
    case "$*" in *' status --missing') ;; *) printf 'mise %s\n' "$*" >>"$CALLS" ;; esac
    [ -z "${TEST_PENDING:-}" ]
    ;;
  *) exit 64 ;;
esac
EOS
chmod +x "$TEST_DIR/bin/"* "$TEST_DIR/tools/"*

export TEST_DIR CALLS
export PATH="$TEST_DIR/bin:/usr/bin:/bin"
export HOME="$TEST_DIR/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share" XDG_CACHE_HOME="$HOME/.cache"
mkdir -p "$HOME/.local/bin"
source_dir="$HOME/ghq/github.com/Ynakatsuka/dotfiles"
expected_https="-S $source_dir init --apply https://github.com/Ynakatsuka/dotfiles.git"
expected_ssh="-S $source_dir init --apply git@github.com:Ynakatsuka/dotfiles.git"

# --- 40_dotfiles.sh: the chezmoi from mise applies the dotfiles, even with another one on PATH ---
bash "$MODULES/40_dotfiles.sh" --dry-run </dev/null >"$OUTPUT" 2>&1 || fail 'dry-run failed'
grep -Fq "[DRY-RUN] chezmoi $expected_https" "$OUTPUT" || fail 'dry-run did not plan the apply'
bash "$MODULES/40_dotfiles.sh" --dry-run <<<y >"$OUTPUT" 2>&1 || fail 'dry-run failed with SSH'
grep -Fq "[DRY-RUN] chezmoi $expected_ssh" "$OUTPUT" || fail 'dry-run did not plan the SSH remote'
[ ! -e "$CALLS" ] && [ ! -e "$TEST_DIR/installed-chezmoi" ] || fail 'dry-run changed the host'

for state in missing installed; do
  : >"$CALLS"
  bash "$MODULES/40_dotfiles.sh" </dev/null >"$OUTPUT" 2>&1 || fail "module failed with chezmoi $state"
  [ "$(<"$CALLS")" = "$expected_https" ] || fail "dotfiles were not applied with chezmoi $state"
done

# --- 40_dotfiles.sh: a prezto fork or a failed chsh does not stop the dotfiles ---
: >"$CALLS"
TEST_PENDING=1 bash "$MODULES/40_dotfiles.sh" </dev/null >"$OUTPUT" 2>&1 || fail 'module stopped at a failed mise bootstrap part'
[ "$(<"$CALLS")" = "mise bootstrap repos apply --skip-dirty
$expected_https
mise bootstrap user apply" ] || fail 'the repositories, dotfiles, or login shell were not applied'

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
