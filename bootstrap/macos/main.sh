#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
ROOT_DIR=$(cd -- "${SCRIPT_DIR}/../.." &>/dev/null && pwd)
# shellcheck source=../lib/common.sh
. "${ROOT_DIR}/bootstrap/lib/common.sh"

PLAN=""

usage() {
  cat <<'USAGE'
macOS bootstrap orchestrator

Usage:
  main.sh --plan <full|standard|minimal> [--dry-run]

Plans:
  full      Homebrew + Xcode tools + Brewfile + system defaults + dotfiles (with age) + mise install
  standard  Homebrew + Xcode tools + Brewfile + dotfiles + mise install (no macOS defaults)
  minimal   Dotfiles only (chezmoi apply)
USAGE
}

while [ $# -gt 0 ]; do
  case "$1" in
    --plan)
      if [ $# -lt 2 ]; then
        warn "--plan requires a value"
        usage
        exit 1
      fi
      shift
      PLAN="$1"
      ;;
    --dry-run) enable_dry_run ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      warn "Unknown option: $1"
      usage
      exit 1
      ;;
  esac
  shift
done

if [ -z "$PLAN" ]; then
  warn "No plan specified."
  usage
  exit 1
fi

require_macos

run_dotfiles() {
  run bash "${SCRIPT_DIR}/45_dotfiles.sh"
}

case "$PLAN" in
  full | standard)
    log "Plan: $PLAN"
    run bash "${SCRIPT_DIR}/00_homebrew.sh"

    if ! BREW=$(resolve_brew); then
      warn "Homebrew not found after install. Aborting."
      exit 1
    fi
    run "$BREW" bundle --file "${SCRIPT_DIR}/Brewfile"

    # A shell started before Homebrew was installed does not have it on PATH.
    activate_brew
    ensure_mise

    # The Homebrew installer already installs the tools on a new Mac, because
    # mise itself comes from the Brewfile. This covers a Mac that lost them.
    apply_mise_bootstrap "$MISE_CONFIG" macos command-line-tools apply ||
      warn "Installing the Command Line Tools failed (try manually: xcode-select --install)"

    if [ "$PLAN" = full ]; then
      log "Applying macOS defaults from mise config"
      apply_mise_bootstrap "$MISE_CONFIG" macos defaults apply
    fi

    run_dotfiles
    run_mise_install
    install_gh_dash

    run "$BREW" cleanup
    ;;

  minimal)
    log "Plan: minimal"
    activate_brew || true
    ensure_mise
    run_dotfiles
    ;;

  *)
    warn "Unknown plan: $PLAN"
    usage
    exit 1
    ;;
esac

log "macOS bootstrap finished."
