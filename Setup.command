#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/scripts/paths.sh"
source "$PROJECT/scripts/check-assets.sh"
require_complete_assets
if [[ ! -x "$BIN" ]]; then
  printf 'Run Install.command before setting up location access.\n' >&2
  exit 1
fi
exec /usr/bin/open -n -W "$APP" --args setup
