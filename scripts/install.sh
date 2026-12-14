#!/bin/bash
set -euo pipefail
umask 077
source "$(dirname "$0")/paths.sh"
source "$PROJECT/scripts/agent.sh"
source "$PROJECT/scripts/check-assets.sh"

if [[ $# != 0 ]]; then
  printf 'Run %s without arguments.\n' "$0" >&2
  exit 2
fi
if [[ "$TASK_UID" == 0 ]]; then
  printf 'Run the installer as the signed-in user without sudo.\n' >&2
  exit 1
fi

require_complete_assets
"$PROJECT/scripts/build.sh"
BUILT_BIN="$PAYLOAD/Contents/MacOS/marchand"
run_check "$BUILT_BIN" check-assets

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
mkdir -p "$SUPPORT" "$HOME/Applications" "$HOME/Library/LaunchAgents"
ROLLBACK="$BUILD/install-rollback-$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$ROLLBACK"
HAD_APP=false
HAD_PLIST=false
WAS_LOADED=false
WAS_DISABLED=false
SERVICE_CHANGED=false
APP_CHANGED=false
PREVIOUS_BIN=""
if [[ -d "$APP" ]]; then
  HAD_APP=true
  /usr/bin/ditto --norsrc "$APP/Contents" "$ROLLBACK/previous-contents"
fi
if [[ -f "$PLIST" ]]; then
  HAD_PLIST=true
  cp "$PLIST" "$ROLLBACK/previous.plist"
  PREVIOUS_BIN="$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$PLIST" 2>/dev/null || true)"
fi
if launchctl print "$SERVICE" >/dev/null 2>&1; then WAS_LOADED=true; fi
if launchctl print-disabled "$DOMAIN" | agent_is_disabled; then WAS_DISABLED=true; fi

stop_service_for_change() {
  local details process_id active attempt
  process_id=""
  if details="$(launchctl print "$SERVICE" 2>&1)"; then
    process_id="$(awk '$1 == "pid" && $2 == "=" {print $3; exit}' <<< "$details")"
    launchctl bootout "$SERVICE" >/dev/null 2>&1 || true
  fi
  for attempt in {1..30}; do
    active="$(known_daemons)" || return 1
    if ! launchctl print "$SERVICE" >/dev/null 2>&1 && [[ -z "$active" ]] && \
       { [[ -z "$process_id" ]] || ! kill -0 "$process_id" 2>/dev/null; }; then return 0; fi
    sleep 0.5
  done
  printf 'Could not confirm that the Marchand agent stopped.\n' >&2
  return 1
}

wait_for_agent() {
  local require_authorization="$1" delay="$2" attempt
  for attempt in {1..20}; do
    if status_matches_agent && [[ -z "$(status_field lastError)" ]] &&
       [[ "$require_authorization" != true || "$(status_field locationAuthorization)" == authorized ]]; then
      return 0
    fi
    sleep "$delay"
  done
  return 1
}

rollback() {
  local result=$?
  local authorization=0
  trap - EXIT

  if [[ "$SERVICE_CHANGED" == true ]] && ! stop_service_for_change; then
    printf 'Rollback stopped to protect the running agent. Recovery files are in %s.\n' "$ROLLBACK" >&2
    exit 1
  fi
  if [[ "$APP_CHANGED" == true ]]; then
    rm -rf -- "$APP"
  fi
  if [[ "$APP_CHANGED" == true && "$HAD_APP" == true ]]; then
    /usr/bin/ditto --norsrc "$ROLLBACK/previous-contents" "$APP/Contents"
    /usr/bin/xattr -cr "$APP"
    /usr/bin/codesign --verify --strict "$APP"
    if ! "$PROJECT/scripts/apply-icon.sh" >/dev/null; then
      printf 'Could not restore the Finder icon. Continuing to restore the agent.\n' >&2
    fi
    "$LSREGISTER" -f "$APP"

    # macOS may require separate permission for the previous build.
    if [[ "$result" != 0 && "$PREVIOUS_BIN" == "$BIN" ]]; then
      "$BIN" has-authorization >/dev/null 2>&1 || authorization=$?
      if [[ "$authorization" == 1 ]]; then
        authorization=0
        if "$BUILT_BIN" check-assets; then
          printf 'Restoring location access for the previous version of Marchand.\n' >&2
          /usr/bin/open -n -W "$APP" --args setup || true
          "$BIN" has-authorization >/dev/null 2>&1 || authorization=$?
        else
          authorization=$?
        fi
      fi
    fi
  fi
  if [[ "$SERVICE_CHANGED" == true ]]; then
    if [[ "$HAD_PLIST" == true ]]; then
      cp "$ROLLBACK/previous.plist" "$PLIST"
    else
      rm -f -- "$PLIST"
    fi
    if [[ "$WAS_LOADED" == true ]]; then
      launchctl enable "$SERVICE"
      if ! launchctl bootstrap "$DOMAIN" "$PLIST"; then
        printf 'Could not reload the previous agent. Recovery files are in %s.\n' "$ROLLBACK" >&2
        exit 1
      fi
      # The agent stays idle while the video set is incomplete.
      if [[ "$result" != 0 && "$authorization" != 3 ]] && ! wait_for_agent false 0.5; then
        printf 'The previous agent did not start. Recovery files are in %s.\n' "$ROLLBACK" >&2
        exit 1
      fi
    fi
    if [[ "$WAS_DISABLED" == true ]]; then launchctl disable "$SERVICE"; fi
  fi
  if [[ "$authorization" != 0 && "$authorization" != 3 ]]; then
    printf 'Run Setup.command to restore location access. Recovery files are in %s.\n' "$ROLLBACK" >&2
    exit 1
  fi
  if [[ "$result" != 0 ]]; then
    printf 'Installation stopped. Recovery files are in %s.\n' "$ROLLBACK" >&2
  fi
  exit "$result"
}

trap rollback EXIT
if [[ "$HAD_APP" == true && "$WAS_LOADED" == true && "$PREVIOUS_BIN" == "$BIN" ]]; then
  SERVICE_CHANGED=true
  stop_service_for_change
fi
APP_CHANGED=true
rm -rf -- "$APP"
/usr/bin/ditto --norsrc "$PAYLOAD" "$APP"
/usr/bin/xattr -cr "$APP"
/usr/bin/codesign --force --sign - --identifier local.marchand "$APP"
/usr/bin/codesign --verify --strict=symlinks "$APP"
"$LSREGISTER" -f "$APP"

setup_needed=false
for check in has-location has-authorization; do
  "$BIN" "$check" >/dev/null 2>&1 || {
    result=$?
    case "$result" in
      1) setup_needed=true ;;
      3) exit 0 ;;
      *) exit "$result" ;;
    esac
  }
done
if [[ "$setup_needed" == true ]]; then
  run_check "$BIN" check-assets
  printf 'Allow Marchand to use your location when macOS prompts you.\n'
  /usr/bin/open -n -W "$APP" --args setup
  run_check "$BIN" has-authorization
fi
run_check "$BIN" doctor

TEMP_PLIST="$ROLLBACK/launch-agent.tmp.plist"
/usr/bin/plutil -create xml1 "$TEMP_PLIST"
/usr/bin/plutil -insert Label -string "$LABEL" "$TEMP_PLIST"
/usr/bin/plutil -insert AssociatedBundleIdentifiers -json '["local.marchand"]' "$TEMP_PLIST"
/usr/bin/plutil -insert ProgramArguments -json '[]' "$TEMP_PLIST"
/usr/bin/plutil -insert ProgramArguments.0 -string "$BIN" "$TEMP_PLIST"
/usr/bin/plutil -insert ProgramArguments.1 -string daemon "$TEMP_PLIST"
/usr/bin/plutil -insert RunAtLoad -bool true "$TEMP_PLIST"
# launchd can restart the agent when the videos or manifest change.
/usr/bin/plutil -insert WatchPaths -json '[]' "$TEMP_PLIST"
/usr/bin/plutil -insert WatchPaths.0 -string "$AERIAL_ROOT/videos" "$TEMP_PLIST"
/usr/bin/plutil -insert WatchPaths.1 -string "$AERIAL_ROOT/manifest/entries.json" "$TEMP_PLIST"
/usr/bin/plutil -insert KeepAlive -json '{"SuccessfulExit":false}' "$TEMP_PLIST"
/usr/bin/plutil -insert ThrottleInterval -integer 10 "$TEMP_PLIST"
/usr/bin/plutil -insert LimitLoadToSessionType -string Aqua "$TEMP_PLIST"
/usr/bin/plutil -insert ProcessType -string Adaptive "$TEMP_PLIST"
/usr/bin/plutil -insert StandardOutPath -string /dev/null "$TEMP_PLIST"
/usr/bin/plutil -insert StandardErrorPath -string /dev/null "$TEMP_PLIST"
/usr/bin/plutil -lint "$TEMP_PLIST"
chmod 600 "$TEMP_PLIST"
SERVICE_CHANGED=true
stop_service_for_change
run_check "$BIN" check-assets
launchctl enable "$SERVICE"
mv "$TEMP_PLIST" "$PLIST"
# The agent applies the current phase on startup. Only it should change the wallpaper.
launchctl bootstrap "$DOMAIN" "$PLIST"
launchctl kickstart "$SERVICE"
if ! wait_for_agent true 1; then
  run_check "$BIN" check-assets
  printf 'The Marchand agent failed its startup check.\n' >&2
  exit 1
fi
"$PROJECT/scripts/apply-icon.sh"
trap - EXIT
rm -rf -- "$ROLLBACK"
printf '\nMarchand is ready. Your wallpaper and screen saver will follow the local daylight cycle.\n'
"$BIN" status
