#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
ROOT_DIR=$(cd -- "${SCRIPT_DIR}/../../.." &>/dev/null && pwd)
# shellcheck source=../../lib/common.sh
. "${ROOT_DIR}/bootstrap/lib/common.sh"

parse_dry_run_args "$@"

require_cmd apt-get

if confirm "Run 'apt-get autoremove'?"; then
  run sudo apt-get autoremove -y
else
  warn "Skipped cleanup"
fi

log "Cleanup module completed"
