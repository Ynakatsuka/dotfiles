#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
ROOT_DIR=$(cd -- "${SCRIPT_DIR}/../../.." &>/dev/null && pwd)
# shellcheck source=../../lib/common.sh
. "${ROOT_DIR}/bootstrap/lib/common.sh"

parse_dry_run_args "$@"

clone_managed_repos

if ! managed_tool_installed chezmoi && ! confirm "Install chezmoi via mise?"; then
  warn "chezmoi not installed; skipped applying the dotfiles"
else
  install_managed_chezmoi

  # Choose remote protocol for chezmoi init
  log "Prepare to initialize chezmoi source"
  log "1) SSH (git@github.com:...) requires working SSH auth"
  log "2) HTTPS (https://github.com/...) works without SSH"
  # read fails at end of input; an unanswered prompt selects HTTPS.
  read -r -p "Use SSH for chezmoi init? [y/N]: " use_ssh || use_ssh=""

  source_dir="$HOME/ghq/github.com/Ynakatsuka/dotfiles"
  remote_https="https://github.com/Ynakatsuka/dotfiles.git"
  remote_ssh="git@github.com:Ynakatsuka/dotfiles.git"

  if [[ "$use_ssh" =~ ^[yY]$ ]]; then
    remote="$remote_ssh"
  else
    remote="$remote_https"
  fi

  if confirm "Run 'chezmoi -S $source_dir init --apply' from $remote ?"; then
    run mkdir -p "$(dirname "$source_dir")"
    # init clones only when the source is missing; an existing checkout is applied
    # as is, without contacting the remote.
    run_managed_chezmoi -S "$source_dir" init --apply "$remote"
  else
    warn "Skipped chezmoi init/apply"
  fi
fi

set_login_shell

log "Dotfiles module completed"
