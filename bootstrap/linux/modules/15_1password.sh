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
require_cmd dpkg
require_cmd dpkg-query
ARCH=$(dpkg --print-architecture)
if [ "$ARCH" != amd64 ]; then
  warn "1Password's Debian package requires amd64 (detected: $ARCH)."
  exit 1
fi

if dpkg-query -W -f='${Status}' 1password 2>/dev/null | grep -Fxq 'install ok installed'; then
  log "1Password already installed; use APT to update it"
else
  log "Installing 1Password"
  ensure_mise
  apply_apt_packages 1password
fi

# The package registers its own source on every install and upgrade. Two sources
# for one repository break apt-get update, so keep only that one.
MISE_SOURCE="$APT_DIR/sources.list.d/mise-1password.sources"
if [ -e "$MISE_SOURCE" ]; then
  package_source="$(list_registered_apt_sources "$(apt_source_uri 1password)")"
  if [ -n "$package_source" ]; then
    run sudo rm -f "$MISE_SOURCE"
  else
    warn "The 1Password package did not register its own APT source; keeping $MISE_SOURCE"
  fi
fi

log "1Password module completed"
