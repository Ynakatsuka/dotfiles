#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
ROOT_DIR=$(cd -- "${SCRIPT_DIR}/../.." &>/dev/null && pwd)
# shellcheck source=../lib/common.sh
. "${ROOT_DIR}/bootstrap/lib/common.sh"
# shellcheck source=../lib/apt.sh
. "${ROOT_DIR}/bootstrap/lib/apt.sh"

WITH_GPU=0
WITH_EXPRESSVPN=0
WITH_1PASSWORD=0
WITH_DOCKER=0
WITH_NVIDIA_CONTAINER=0
WITH_CLIS=0
WITH_DOTFILES=0
WITH_CLEANUP=0
WITH_MISE_INSTALL=0
XDG_ENGLISH_DIRS=0
USER_ONLY=0
PLAN=""
SKIP_AGE=0

usage() {
  cat <<'USAGE'
linux bootstrap orchestrator

Usage:
  main.sh [options]

Options:
  --plan <full|standard|minimal>  Deploy plan (auto-sets flags).
  --with-gpu                 Install NVIDIA driver/toolkit (guarded).
  --with-expressvpn          Install ExpressVPN (guarded).
  --with-1password           Install 1Password and its APT update repository (amd64).
  --with-docker              Install Docker CE + plugins.
  --with-nvidia-container    Install NVIDIA Container Toolkit.
  --with-clis                Install age/tailscale/claude/antigravity.
  --with-dotfiles            Setup prezto/tpm/chezmoi (guarded).
  --with-cleanup             Run apt autoremove at the end.
  --xdg-english-dirs         Convert XDG user dirs to English (guarded).
  --user-only                Skip base packages and reject modules that need sudo.
                             Run only CLIs + dotfiles (the Tailscale prompt uses sudo).
  --dry-run                  Show planned actions only.
  -h, --help                 Show help.

Plans:
  full      Base packages (sudo) + 1Password + Docker + CLIs (with age) + dotfiles + mise install
  standard  CLIs + dotfiles + mise install (no sudo except the optional Tailscale install;
            age is installed by mise after the first apply)
  minimal   Dotfiles only (chezmoi apply)

Every run needs mise and offers to install it for the current user when missing.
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
    --with-gpu) WITH_GPU=1 ;;
    --with-expressvpn) WITH_EXPRESSVPN=1 ;;
    --with-1password) WITH_1PASSWORD=1 ;;
    --with-docker) WITH_DOCKER=1 ;;
    --with-nvidia-container) WITH_NVIDIA_CONTAINER=1 ;;
    --with-clis) WITH_CLIS=1 ;;
    --with-dotfiles) WITH_DOTFILES=1 ;;
    --with-cleanup) WITH_CLEANUP=1 ;;
    --xdg-english-dirs) XDG_ENGLISH_DIRS=1 ;;
    --user-only)
      USER_ONLY=1
      WITH_CLIS=1
      WITH_DOTFILES=1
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

# Apply plan presets (override individual flags)
case "$PLAN" in
  full)
    WITH_1PASSWORD=1
    WITH_DOCKER=1
    WITH_CLIS=1
    WITH_DOTFILES=1
    WITH_CLEANUP=1
    WITH_MISE_INSTALL=1
    ;;
  standard)
    USER_ONLY=1
    WITH_CLIS=1
    WITH_DOTFILES=1
    WITH_MISE_INSTALL=1
    SKIP_AGE=1
    ;;
  minimal)
    USER_ONLY=1
    WITH_DOTFILES=1
    ;;
  "")
    ;; # no plan specified, use individual flags
  *)
    warn "Unknown plan: $PLAN"
    usage
    exit 1
    ;;
esac

if [ "$USER_ONLY" -eq 1 ]; then
  for sudo_module in "gpu=$WITH_GPU" "expressvpn=$WITH_EXPRESSVPN" "1password=$WITH_1PASSWORD" \
    "docker=$WITH_DOCKER" "nvidia-container=$WITH_NVIDIA_CONTAINER" "cleanup=$WITH_CLEANUP"; do
    if [ "${sudo_module#*=}" -eq 1 ]; then
      warn "--with-${sudo_module%=*} requires sudo; use it without --user-only or a user-only plan."
      exit 1
    fi
  done
fi

if [ "$USER_ONLY" -eq 0 ]; then
  require_ubuntu_2204
  require_cmd apt-get
else
  require_ubuntu
  # Keep mise from asking for sudo, for example to change the login shell.
  export MISE_SYSTEM_PACKAGES_SUDO=false
fi

ensure_mise

# Build flag arrays up-front so module invocations can pass them quoted.
# Arrays let us avoid SC2046 word-splitting warnings without disabling the check.
DRY_RUN_ARGS=()
if [ "$DRY_RUN" -eq 1 ]; then DRY_RUN_ARGS=(--dry-run); fi
XDG_ARGS=()
if [ "$XDG_ENGLISH_DIRS" -eq 1 ]; then XDG_ARGS=(--xdg-english-dirs); fi
SKIP_AGE_ARGS=()
if [ "$SKIP_AGE" -eq 1 ]; then SKIP_AGE_ARGS=(--skip-age); fi

if [ "$USER_ONLY" -eq 0 ]; then
  log "Running 00_base.sh"
  "${SCRIPT_DIR}/modules/00_base.sh" "${DRY_RUN_ARGS[@]}" "${XDG_ARGS[@]}"
else
  log "Skipping 00_base.sh (user-only mode)"
fi

if [ "$WITH_EXPRESSVPN" -eq 1 ]; then
  log "Running 05_expressvpn.sh"
  "${SCRIPT_DIR}/modules/05_expressvpn.sh" "${DRY_RUN_ARGS[@]}"
fi

if [ "$WITH_1PASSWORD" -eq 1 ]; then
  log "Running 15_1password.sh"
  "${SCRIPT_DIR}/modules/15_1password.sh" "${DRY_RUN_ARGS[@]}"
fi

if [ "$WITH_DOCKER" -eq 1 ]; then
  log "Running 20_docker.sh"
  "${SCRIPT_DIR}/modules/20_docker.sh" "${DRY_RUN_ARGS[@]}"
fi

if [ "$WITH_NVIDIA_CONTAINER" -eq 1 ]; then
  log "Installing NVIDIA Container Toolkit"
  apply_apt_packages nvidia-container
fi

GPU_DONE=0
if [ "$WITH_GPU" -eq 1 ]; then
  log "Running 10_gpu_nvidia.sh (explicit)"
  "${SCRIPT_DIR}/modules/10_gpu_nvidia.sh" "${DRY_RUN_ARGS[@]}"
  GPU_DONE=1
fi

# Auto-detect NVIDIA GPU and offer installation with confirmation; the driver
# install needs sudo, so user-only plans skip it.
if [ "$GPU_DONE" -eq 0 ] && [ "$USER_ONLY" -eq 0 ] && has_nvidia_gpu; then
  if confirm "NVIDIA GPU detected. Install driver/CUDA now?"; then
    log "Running 10_gpu_nvidia.sh (auto-detected)"
    "${SCRIPT_DIR}/modules/10_gpu_nvidia.sh" "${DRY_RUN_ARGS[@]}"
    GPU_DONE=1
  else
    warn "Skipped GPU installation despite detection"
  fi
fi

if [ "$WITH_CLIS" -eq 1 ]; then
  log "Running 30_clis.sh"
  "${SCRIPT_DIR}/modules/30_clis.sh" "${DRY_RUN_ARGS[@]}" "${SKIP_AGE_ARGS[@]}"
fi

if [ "$WITH_DOTFILES" -eq 1 ]; then
  log "Running 40_dotfiles.sh"
  "${SCRIPT_DIR}/modules/40_dotfiles.sh" "${DRY_RUN_ARGS[@]}"
fi

if [ "$WITH_MISE_INSTALL" -eq 1 ]; then
  run_mise_install
fi

# Post-mise tasks (need tools provided by `mise install`).
if [ "$WITH_CLIS" -eq 1 ]; then
  install_gh_dash
fi

if [ "$WITH_CLEANUP" -eq 1 ]; then
  log "Running 99_cleanup.sh"
  "${SCRIPT_DIR}/modules/99_cleanup.sh" "${DRY_RUN_ARGS[@]}"
fi

log "Linux bootstrap finished."
