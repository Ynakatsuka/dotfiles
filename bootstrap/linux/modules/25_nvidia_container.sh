#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
ROOT_DIR=$(cd -- "${SCRIPT_DIR}/../../.." &>/dev/null && pwd)
# shellcheck source=../../lib/common.sh
. "${ROOT_DIR}/bootstrap/lib/common.sh"

parse_dry_run_args "$@"

require_ubuntu
require_cmd curl
require_cmd apt-get

KEYRING=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
SOURCES_LIST=/etc/apt/sources.list.d/nvidia-container-toolkit.list

# Usage: install_from_url <URL> <destination> <filter command...>
# Write the destination only after the download and filter succeed; otherwise
# the next run would skip a broken file as "already present".
install_from_url() {
  run bash -c 'set -euo pipefail
url=$1 dest=$2
shift 2
tmp=$(mktemp)
trap "rm -f -- \"\$tmp\"" EXIT
curl -fsSL "$url" | "$@" >"$tmp"
sudo install -m 0644 "$tmp" "$dest"' _ "$@"
}

log "Installing NVIDIA Container Toolkit"
if [ -f "$KEYRING" ]; then
  log "NVIDIA Container Toolkit GPG keyring already present; skipping write"
else
  install_from_url https://nvidia.github.io/libnvidia-container/gpgkey "$KEYRING" gpg --dearmor
fi
if [ -f "$SOURCES_LIST" ]; then
  log "NVIDIA Container Toolkit sources list already present; skipping write"
else
  install_from_url https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list "$SOURCES_LIST" \
    sed "s#deb https://#deb [signed-by=${KEYRING}] https://#g"
fi
run sudo apt-get update -y
run sudo apt-get install -y nvidia-container-toolkit

log "NVIDIA Container Toolkit module completed"
