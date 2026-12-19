#!/usr/bin/env bash
# Shared utility functions for bootstrap modules.
#
# Intentionally NO `set -euo pipefail` here: this file is sourced, so those
# options would leak into and alter the calling script. Each entrypoint sets
# its own strict mode.

[[ -n "${_COMMON_SH_LOADED:-}" ]] && return 0
_COMMON_SH_LOADED=1

DRY_RUN=0

log() { printf '[INFO] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }

enable_dry_run() { DRY_RUN=1; }

# Parse the arguments of a module whose only option is --dry-run.
parse_dry_run_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run) enable_dry_run ;;
      *)
        warn "Unknown option: $1"
        exit 1
        ;;
    esac
    shift
  done
}

run() {
  if [ "${DRY_RUN:-0}" -eq 1 ]; then
    echo "[DRY-RUN] $*"
  else
    "$@"
  fi
}

confirm() {
  local answer
  printf '%s [y/N]: ' "$1"
  read -r answer
  [[ "$answer" =~ ^[yY]$ ]]
}

require_ubuntu() {
  local id
  id=$(. /etc/os-release 2>/dev/null && echo "${ID:-}")
  if [[ "$id" != "ubuntu" ]]; then
    echo "[ERROR] This script requires Ubuntu (detected: ${id:-unknown})." >&2
    exit 1
  fi
}

require_ubuntu_2204() {
  require_ubuntu
  local ver
  ver=$(. /etc/os-release 2>/dev/null && echo "${VERSION_ID:-}")
  if [[ "$ver" != "22.04" ]]; then
    echo "[ERROR] Ubuntu 22.04 required (detected: ${ver:-unknown})." >&2
    exit 1
  fi
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "[ERROR] Required command not found: $1" >&2
    exit 1
  fi
}

has_nvidia_gpu() {
  lspci 2>/dev/null | grep -qi nvidia
}

# Install a CLI via its vendor's install script when not already present.
# Usage: install_cli_via_script <command> <display name> <script URL>
install_cli_via_script() {
  local cmd="$1" name="$2" url="$3"
  if command -v "$cmd" >/dev/null 2>&1; then
    log "$name already installed, skipping"
    return 0
  fi
  if ! confirm "Install $name (native installer)?"; then
    warn "Skipped $name installation"
    return 0
  fi
  run bash -lc '_s=$(mktemp) && curl --fail -fsSL "$1" -o "$_s" && bash "$_s" && rm -f "$_s"' _ "$url"
}

resolve_brew() {
  if [ -x "/opt/homebrew/bin/brew" ]; then
    echo "/opt/homebrew/bin/brew"
  elif [ -x "/usr/local/bin/brew" ]; then
    echo "/usr/local/bin/brew"
  elif command -v brew >/dev/null 2>&1; then
    command -v brew
  else
    return 1
  fi
}

activate_brew() {
  if command -v brew >/dev/null 2>&1; then
    return 0
  fi

  local brew_cmd
  brew_cmd=$(resolve_brew) || return 1
  eval "$("$brew_cmd" shellenv)"
}

resolve_mise() {
  if command -v mise >/dev/null 2>&1; then
    command -v mise
  elif [ -x "$HOME/.local/bin/mise" ]; then
    printf '%s\n' "$HOME/.local/bin/mise"
  else
    return 1
  fi
}

# Keep the caller's shell mode: macOS standalone uses -c, Linux uses -lc.
install_chezmoi_official() {
  run bash "$1" 'sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin"'
}

# gh is mise-managed, so call this after run_mise_install.
install_gh_dash() {
  local gh_bin=""
  if command -v gh >/dev/null 2>&1; then
    gh_bin="gh"
  elif [ -x "$HOME/.local/share/mise/shims/gh" ]; then
    gh_bin="$HOME/.local/share/mise/shims/gh"
  fi

  if [ -z "$gh_bin" ]; then
    warn "gh not found (expected mise-managed); skipping gh-dash installation."
    return 0
  fi

  if ! "$gh_bin" auth status >/dev/null 2>&1; then
    warn "gh is not authenticated; run 'gh auth login', then 'gh extension install dlvhdr/gh-dash'."
    return 0
  fi

  if "$gh_bin" extension list 2>/dev/null | grep -q dlvhdr/gh-dash; then
    log "gh-dash already installed, skipping"
  elif confirm "Install gh-dash (GitHub CLI extension for PR/issue dashboard)?"; then
    run "$gh_bin" extension install dlvhdr/gh-dash
  fi
}

run_mise_install() {
  local mise_cmd
  if mise_cmd="$(resolve_mise)"; then
    log "Running mise install"
    run "$mise_cmd" install
  else
    warn "mise not found. Skipping mise install."
  fi
}

require_macos() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "[ERROR] This script requires macOS." >&2
    exit 1
  fi
}
