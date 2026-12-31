#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

# The minimal plan runs without Homebrew; use it only when present.
activate_brew || true

log "Dotfiles setup (prezto/tpm/chezmoi/mise)"

if ! command -v git >/dev/null 2>&1; then
  warn "git is required. Run 'xcode-select --install' first."
  exit 1
fi

clone_managed_repos

install_managed_chezmoi

# Choose remote protocol for chezmoi init
log "Prepare to initialize chezmoi source"
log "1) SSH (git@github.com:...) requires working SSH auth"
log "2) HTTPS (https://github.com/...) works without SSH"
read -r -p "Use SSH for chezmoi init? [y/N]: " use_ssh

source_dir="$HOME/ghq/github.com/Ynakatsuka/dotfiles"
remote_https="https://github.com/Ynakatsuka/dotfiles.git"
remote_ssh="git@github.com:Ynakatsuka/dotfiles.git"

if [[ "$use_ssh" =~ ^[yY]$ ]]; then
  remote="$remote_ssh"
else
  remote="$remote_https"
fi

if confirm "Run 'chezmoi -S $source_dir init --apply' from $remote ?"; then
  mkdir -p "$(dirname "$source_dir")"
  run_managed_chezmoi -S "$source_dir" init --apply "$remote"
else
  warn "Skipped chezmoi init/apply"
fi

set_login_shell

# Install agent CLIs via their vendor install scripts
install_cli_via_script claude "Claude Code" https://claude.ai/install.sh
install_cli_via_script agy "Antigravity CLI" https://antigravity.google/cli/install.sh

log "Dotfiles setup completed"
