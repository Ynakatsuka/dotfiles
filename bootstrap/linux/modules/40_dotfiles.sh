#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
ROOT_DIR=$(cd -- "${SCRIPT_DIR}/../../.." &>/dev/null && pwd)
# shellcheck source=../../lib/common.sh
. "${ROOT_DIR}/bootstrap/lib/common.sh"

parse_dry_run_args "$@"

if [ -d "${ZDOTDIR:-$HOME}/.zprezto" ]; then
  log "prezto already installed, skipping"
elif confirm "Clone prezto?"; then
  run git clone --recursive https://github.com/sorin-ionescu/prezto.git "${ZDOTDIR:-$HOME}/.zprezto"
fi

if [ -d "$HOME/.tmux/plugins/tpm" ]; then
  log "tpm already installed, skipping"
elif confirm "Clone tmux plugin manager (tpm)?"; then
  run git clone https://github.com/tmux-plugins/tpm "$HOME/.tmux/plugins/tpm"
fi

chezmoi_cmd=""
if command -v chezmoi >/dev/null 2>&1; then
  chezmoi_cmd="$(command -v chezmoi)"
elif [ -x "$HOME/.local/bin/chezmoi" ]; then
  chezmoi_cmd="$HOME/.local/bin/chezmoi"
elif confirm "Install chezmoi?"; then
  install_chezmoi_official -lc
  chezmoi_cmd="$HOME/.local/bin/chezmoi"
fi

if [ -z "$chezmoi_cmd" ]; then
  warn "chezmoi not installed; skipped applying the dotfiles"
else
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
    run "$chezmoi_cmd" -S "$source_dir" init --apply "$remote"
  else
    warn "Skipped chezmoi init/apply"
  fi
fi

if [ "$(getent passwd "$USER" | cut -d: -f7)" = "$(command -v zsh 2>/dev/null)" ]; then
  log "Login shell already zsh, skipping"
elif confirm "Change login shell to zsh?"; then
  run chsh -s "$(command -v zsh)" || warn "chsh failed (try manually: chsh -s $(command -v zsh))"
fi

log "Dotfiles module completed"
