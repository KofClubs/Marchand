#!/bin/bash
# Restore the wallpaper and screen saver only after disabling and stopping the agent.
set -euo pipefail
source "$(dirname "$0")/paths.sh"
source "$PROJECT/scripts/check-assets.sh"
require_complete_assets
source "$PROJECT/scripts/agent.sh"

fail() { printf '%s\n' "$1" >&2; exit 1; }

job_exists() {
  if JOB_DETAILS="$(/bin/launchctl print "$SERVICE" 2>&1)"; then
    return 0
  fi
  case "$JOB_DETAILS" in
    *"Could not find service \"$LABEL\""*|*"Could not find service $LABEL"*|*"Could not find specified service"*)
      return 1 ;;
    *)
      printf '%s\n' "$JOB_DETAILS" >&2
      fail 'Could not check the Marchand agent. The wallpaper and screen saver are unchanged.' ;;
  esac
}

/bin/launchctl print "$DOMAIN" >/dev/null 2>&1 || fail 'Could not access the current login session.'
AGENT_PID=""
if job_exists; then
  AGENT_PID="$(/usr/bin/awk '/^[[:space:]]*pid = [0-9]+$/ { print $3; exit }' <<< "$JOB_DETAILS")"
  REGISTERED_BIN="$(/usr/bin/awk '$1 == "program" && $2 == "=" {sub(/^[[:space:]]*program = /, ""); print; exit}' <<< "$JOB_DETAILS")"
elif [[ -f "$PLIST" ]]; then
  REGISTERED_BIN="$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$PLIST" 2>/dev/null || true)"
else
  REGISTERED_BIN=""
fi
if [[ -n "$REGISTERED_BIN" && "$REGISTERED_BIN" != "$BIN" ]]; then
  fail 'The registered agent belongs to another app. No changes were made.'
fi
if ! /bin/launchctl disable "$SERVICE"; then
  fail 'Could not disable the Marchand agent. The wallpaper and screen saver are unchanged.'
fi
if ! /bin/launchctl print-disabled "$DOMAIN" | agent_is_disabled; then
  fail 'Could not verify that the agent is disabled. The wallpaper and screen saver are unchanged.'
fi

# The agent may already be absent. Verify that it stopped before restoring anything.
BOOTOUT_DETAILS="$(/bin/launchctl bootout "$SERVICE" 2>&1 || true)"
STOPPED=false
for ((attempt = 0; attempt < 30; attempt++)); do
  JOB_PRESENT=false
  if job_exists; then JOB_PRESENT=true; fi
  ACTIVE_PIDS="$(known_daemons)" || fail 'Could not check for running Marchand processes.'
  ORIGINAL_ALIVE=false
  if [[ -n "$AGENT_PID" ]] && /bin/ps -p "$AGENT_PID" -o pid= >/dev/null 2>&1; then
    ORIGINAL_ALIVE=true
  fi
  if [[ "$JOB_PRESENT" == false && "$ORIGINAL_ALIVE" == false && -z "$ACTIVE_PIDS" ]]; then
    STOPPED=true
    break
  fi
  /bin/sleep 0.5
done
if [[ "$STOPPED" != true ]]; then
  if [[ -n "$BOOTOUT_DETAILS" ]]; then printf '%s\n' "$BOOTOUT_DETAILS" >&2; fi
  fail 'Could not confirm that the agent stopped. The wallpaper and screen saver are unchanged.'
fi
if [[ -e "$PLIST" || -L "$PLIST" ]]; then
  [[ -f "$PLIST" || -L "$PLIST" ]] || fail 'The agent configuration has an unexpected file type.'
  rm -- "$PLIST" || fail 'The agent stopped, but its launch configuration could not be removed.'
fi
require_complete_assets
if [[ ! -x "$BIN" ]]; then
  fail 'The agent is disabled. Marchand is missing, so the wallpaper and screen saver could not be restored.'
fi
if ! "$BIN" restore; then
  fail 'The agent is disabled, but Marchand could not restore the wallpaper and screen saver.'
fi
printf 'The Marchand agent is disabled. The app and its saved location remain on this Mac. Run Install.command to enable it again.\n'
