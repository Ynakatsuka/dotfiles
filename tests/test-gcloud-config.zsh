#!/usr/bin/env zsh
# Verify the per-directory gcloud switch, the manual override behind Ctrl+G, and
# that every reader honors CLOUDSDK_CONFIG. Real gcloud is not needed.

set -eu

repo_root=${0:A:h:h}

fail() {
    print -u2 -- "FAIL: $*"
    exit 1
}

assert_equal() {
    [[ "$2" == "$1" ]] || fail "$3 (expected: ${(qqq)1}, actual: ${(qqq)2})"
}

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/gcloud-config-test.XXXXXX")
tmp_dir=${tmp_dir:A}
trap 'rm -rf "$tmp_dir"' EXIT
mkdir -p "$tmp_dir/gcloud" "$tmp_dir/repo-a" "$tmp_dir/other"

export HOME="$tmp_dir/home"
export XDG_CONFIG_HOME="$tmp_dir/unused-xdg"
export CLOUDSDK_CONFIG="$tmp_dir/gcloud"
unset CLOUDSDK_ACTIVE_CONFIG_NAME GOOGLE_APPLICATION_CREDENTIALS
print -l 'repo-a:config-a' ':config-default' >"$CLOUDSDK_CONFIG/config-map"
touch "$CLOUDSDK_CONFIG/adc_config-a.json" "$CLOUDSDK_CONFIG/adc_manual.json"

gcloud() {
    [[ "$1 $2 $3" == 'config configurations activate' ]] || fail "unexpected gcloud call: $*"
    [[ "$4" != missing ]] || return 1
    print -r -- "$4" >"$CLOUDSDK_CONFIG/active_config"
}

cd "$tmp_dir/repo-a"
source "$repo_root/home/private_dot_config/zsh/gcloud.zsh"
assert_equal config-a "$CLOUDSDK_ACTIVE_CONFIG_NAME" 'the directory rule was not applied'
assert_equal "$CLOUDSDK_CONFIG/adc_config-a.json" "$GOOGLE_APPLICATION_CREDENTIALS" 'the ADC file was not applied'

gcloud-activate manual
assert_equal manual "$CLOUDSDK_ACTIVE_CONFIG_NAME" 'the directory rule overrode a manual activation'
assert_equal "$CLOUDSDK_CONFIG/adc_manual.json" "$GOOGLE_APPLICATION_CREDENTIALS" 'the ADC file did not follow a manual activation'

if gcloud-activate missing; then
    fail 'activating a missing configuration succeeded'
fi
if gcloud-activate --help 2>/dev/null; then
    fail 'an option was accepted as a configuration name'
fi
assert_equal manual "$CLOUDSDK_ACTIVE_CONFIG_NAME" 'a failed activation changed the configuration'

cd "$tmp_dir/other"
assert_equal config-default "$CLOUDSDK_ACTIVE_CONFIG_NAME" 'a directory change did not reapply the rules'
[[ -z "${GOOGLE_APPLICATION_CREDENTIALS:-}" ]] || fail 'a stale ADC file was kept'

functions[gcloud_prompt_info]=$(
    source "$repo_root/home/private_dot_config/zsh/prompt.zsh" >/dev/null
    print -r -- "${functions[gcloud_prompt_info]}"
)
unset CLOUDSDK_ACTIVE_CONFIG_NAME
assert_equal ' [%F{220}manual%f]' "$(gcloud_prompt_info)" 'the prompt did not read CLOUDSDK_CONFIG'

print 'test-gcloud-config: OK'
