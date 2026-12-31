#!/usr/bin/env bash
# Shared utility functions for bootstrap modules.
#
# Intentionally NO `set -euo pipefail` here: this file is sourced, so those
# options would leak into and alter the calling script. Each entrypoint sets
# its own strict mode.

[[ -n "${_COMMON_SH_LOADED:-}" ]] && return 0
_COMMON_SH_LOADED=1

DRY_RUN=0

# The oldest mise that supports every [bootstrap] section used by this repository.
MISE_MIN_VERSION=2026.11.16
BOOTSTRAP_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." &>/dev/null && pwd)
MISE_CONFIG="$(dirname -- "$BOOTSTRAP_DIR")/home/private_dot_config/mise/config.toml"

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

# Install mise when missing and refuse one that is too old for the managed config.
ensure_mise() {
  local mise_cmd version
  if ! resolve_mise >/dev/null; then
    require_cmd curl
    if ! confirm "Install mise (via official installer)? The bootstrap cannot continue without it."; then
      echo "[ERROR] mise is required." >&2
      exit 1
    fi
    run bash -lc '_s=$(mktemp) && curl --fail -sS https://mise.run -o "$_s" && sh "$_s" && rm -f "$_s"'
    if [ "$DRY_RUN" -eq 1 ]; then return 0; fi
  fi

  if ! mise_cmd="$(resolve_mise)"; then
    echo "[ERROR] mise was installed but not found on PATH or in ~/.local/bin." >&2
    exit 1
  fi
  version="$("$mise_cmd" --version | awk '{ print $1 }')"
  if ! printf '%s\n' "$MISE_MIN_VERSION" "$version" | sort -V -C; then
    echo "[ERROR] mise $MISE_MIN_VERSION or later is required (found: $version). Run 'mise self-update' or 'brew upgrade mise'." >&2
    exit 1
  fi
}

# Usage: mise_with_config <config file> <mise arguments...>
# Load only the given file, so the result does not depend on whether chezmoi has
# deployed the mise config yet. mise reads settings before it applies -C, so run it
# from / to leave out ~/.config/mise and project configs.
mise_with_config() {
  local config="$1" mise_cmd
  shift
  if ! mise_cmd="$(resolve_mise)"; then
    if [ "$DRY_RUN" -eq 0 ]; then
      echo "[ERROR] mise is required. Run bootstrap/<os>/main.sh, which installs it." >&2
      return 1
    fi
    mise_cmd=mise
  fi
  (cd / && run env MISE_GLOBAL_CONFIG_FILE="$config" MISE_YES=1 "$mise_cmd" "$@")
}

# Read-only variant that also runs during a dry run. Fails when mise is missing.
query_mise_with_config() {
  resolve_mise >/dev/null || return 1
  DRY_RUN=0 mise_with_config "$@"
}

# Usage: apply_mise_bootstrap <config file> <part arguments...>
# A dry run lists what mise itself would change when mise is available.
apply_mise_bootstrap() {
  local config="$1"
  shift
  if [ "$DRY_RUN" -eq 1 ] && resolve_mise >/dev/null; then
    DRY_RUN=0 mise_with_config "$config" bootstrap "$@" --dry-run
  else
    mise_with_config "$config" bootstrap "$@"
  fi
}

managed_tool_installed() {
  query_mise_with_config "$MISE_CONFIG" where "$1" &>/dev/null
}

# Install one tool at the version in the managed mise config.
install_managed_tool() {
  if managed_tool_installed "$1"; then
    log "$1 already installed via mise, skipping"
  else
    mise_with_config "$MISE_CONFIG" install "$1"
  fi
}

# Install what the first apply needs before `mise install` runs: the dotfiles
# templates and modify scripts call jq.
install_managed_chezmoi() {
  install_managed_tool chezmoi
  install_managed_tool jq
}

# Run the chezmoi installed by mise, with the jq from mise on PATH.
run_managed_chezmoi() {
  local tool_paths=""
  if [ "$DRY_RUN" -eq 0 ]; then
    tool_paths="$(query_mise_with_config "$MISE_CONFIG" bin-paths chezmoi jq | paste -sd: -)"
  fi
  PATH="${tool_paths:+$tool_paths:}$PATH" run chezmoi "$@"
}

# Clone the repositories in [bootstrap.repos] (prezto and tpm).
clone_managed_repos() {
  if query_mise_with_config "$MISE_CONFIG" bootstrap repos status --missing &>/dev/null; then
    log "prezto and tpm already installed, skipping"
  elif confirm "Clone prezto and tmux plugin manager (tpm)?"; then
    # mise leaves a checkout with local edits or another origin, such as a fork, as it is.
    apply_mise_bootstrap "$MISE_CONFIG" repos apply --skip-dirty || warn "Not every repository matches [bootstrap.repos]; continuing"
  else
    warn "Skipped cloning prezto and tpm"
  fi
}

# Apply [bootstrap.user].
set_login_shell() {
  if query_mise_with_config "$MISE_CONFIG" bootstrap user status --missing &>/dev/null; then
    log "Login shell already zsh, skipping"
  elif confirm "Change login shell to zsh?"; then
    apply_mise_bootstrap "$MISE_CONFIG" user apply || warn "Changing the login shell failed (try manually: chsh -s \"\$(command -v zsh)\")"
  else
    log "Keeping current login shell"
  fi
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
