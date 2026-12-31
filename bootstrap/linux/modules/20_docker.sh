#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
ROOT_DIR=$(cd -- "${SCRIPT_DIR}/../../.." &>/dev/null && pwd)
# shellcheck source=../../lib/common.sh
. "${ROOT_DIR}/bootstrap/lib/common.sh"
# shellcheck source=../../lib/apt.sh
. "${ROOT_DIR}/bootstrap/lib/apt.sh"

parse_dry_run_args "$@"

require_ubuntu

log "Installing Docker"
apply_apt_packages docker

if confirm "Add current user to docker group (requires re-login)?"; then
  run sudo gpasswd -a "$USER" docker
  warn "Please re-login to apply group changes."
fi

log "Docker module completed"
