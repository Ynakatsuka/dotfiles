#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
ROOT_DIR=$(cd -- "${SCRIPT_DIR}/../../.." &>/dev/null && pwd)
# shellcheck source=../../lib/common.sh
. "${ROOT_DIR}/bootstrap/lib/common.sh"
# shellcheck source=../../lib/apt.sh
. "${ROOT_DIR}/bootstrap/lib/apt.sh"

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

# uv, direnv, and gcloud are managed by mise (see private_dot_config/mise/config.toml).

# chezmoi secrets use post-quantum age recipients, which need age 1.3.0 or later.
# Ubuntu's apt package is older, so install the version pinned in the mise config
# before `chezmoi init`; the chezmoi templates prefer mise installs.
if [ "$SKIP_AGE" -eq 0 ]; then
  if managed_tool_installed age || confirm "Install age (file encryption) via mise?"; then
    install_managed_tool age
  fi
fi

if command -v tailscale >/dev/null 2>&1; then
  log "tailscale already installed, skipping"
elif confirm "Install Tailscale? (uses sudo; login needs manual 'sudo tailscale up')"; then
  # User-only plans turn sudo off for mise; this answer allows it for Tailscale.
  MISE_SYSTEM_PACKAGES_SUDO=true apply_apt_packages tailscale
  warn "Run 'sudo tailscale up' manually after installation."
fi

install_cli_via_script claude "Claude Code" https://claude.ai/install.sh
install_cli_via_script agy "Antigravity CLI" https://antigravity.google/cli/install.sh

log "CLIs module completed"
