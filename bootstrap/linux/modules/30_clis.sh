#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
ROOT_DIR=$(cd -- "${SCRIPT_DIR}/../../.." &>/dev/null && pwd)
# shellcheck source=../../lib/common.sh
. "${ROOT_DIR}/bootstrap/lib/common.sh"

SKIP_AGE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) enable_dry_run ;;
    --skip-age) SKIP_AGE=1 ;;
    *)
      warn "Unknown option: $1"
      exit 1
      ;;
  esac
  shift
done

require_ubuntu

# gh is managed by mise (see private_dot_config/mise/config.toml). gh-dash extension is installed
# from main.sh after `mise install` completes.

if resolve_mise >/dev/null 2>&1; then
  log "mise already installed, skipping"
elif confirm "Install mise (via official installer)?"; then
  run bash -lc '_s=$(mktemp) && curl --fail -sS https://mise.run -o "$_s" && sh "$_s" && rm -f "$_s"'
  warn "Restart your shell or source the activation in your rc to use mise."
fi

# uv, direnv, and gcloud are managed by mise (see private_dot_config/mise/config.toml).

# chezmoi secrets use post-quantum age recipients, which need age 1.3.0 or later.
# Ubuntu's apt package is older, so install the version pinned in the mise config
# before `chezmoi init`; the chezmoi templates prefer mise installs.
MISE_CONFIG_DIR="${ROOT_DIR}/home/private_dot_config/mise"
if [ "$SKIP_AGE" -eq 0 ]; then
  if ! mise_cmd="$(resolve_mise)"; then
    warn "mise not found; skipping age installation."
  elif "$mise_cmd" -C "$MISE_CONFIG_DIR" where age >/dev/null 2>&1; then
    log "age already installed via mise, skipping"
  elif confirm "Install age (file encryption) via mise?"; then
    run "$mise_cmd" -C "$MISE_CONFIG_DIR" install age
  fi
fi

if command -v tailscale >/dev/null 2>&1; then
  log "tailscale already installed, skipping"
elif confirm "Install Tailscale? (uses sudo; login needs manual 'sudo tailscale up')"; then
  run bash -lc '_s=$(mktemp) && curl --fail -fsSL https://tailscale.com/install.sh -o "$_s" && sh "$_s" && rm -f "$_s"'
  warn "Run 'sudo tailscale up' manually after installation."
fi

install_cli_via_script claude "Claude Code" https://claude.ai/install.sh
install_cli_via_script agy "Antigravity CLI" https://antigravity.google/cli/install.sh

log "CLIs module completed"
