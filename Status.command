#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/scripts/paths.sh"
source "$PROJECT/scripts/check-assets.sh"

if [[ ! -x "$BIN" ]]; then
  run_check asset_probe assets
  printf 'Marchand is ready to install. Run Install.command to continue.\n'
  exit 0
fi

# Older installations may lack the combined report. Prefer the installed
# version, then use a local build if the user has already compiled an update.
for cli in "$BIN" "$BUILD/release/marchand"; do
  if [[ "$cli" != "$BIN" && ! -f "$SUPPORT/status.json" ]]; then continue; fi
  if supports_command "$cli" report; then
    run_check "$cli" report
    source "$PROJECT/scripts/agent.sh"
    if status_matches_agent; then
      printf '\nThe saved status matches the running agent.\n'
    else
      printf '\nMarchand could not verify the running agent. The saved status may be out of date.\n'
    fi
    exit 0
  fi
done

run_check asset_probe assets
printf 'Run Install.command to update Marchand and see the full status report.\n'
