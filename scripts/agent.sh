#!/bin/bash
# Source paths.sh before using these launchd settings and agent checks.
TASK_UID="$(id -u)"
DOMAIN="gui/$TASK_UID"
LABEL="local.marchand.agent"
SERVICE="$DOMAIN/$LABEL"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

agent_is_disabled() {
  /usr/bin/awk -v label="$LABEL" '
    $1 == "\"" label "\"" && $2 == "=>" && ($3 == "true" || $3 == "disabled") { disabled = 1 }
    END { exit !disabled }'
}

known_daemons() {
  /bin/ps -ww -axo pid=,uid=,command= | /usr/bin/awk \
    -v task_uid="$TASK_UID" -v plain="$BIN" -v daemon="$BIN daemon" '
      $2 == task_uid {
        process_id = $1
        sub(/^[[:space:]]*[0-9]+[[:space:]]+[0-9]+[[:space:]]+/, "")
        if ($0 == daemon || $0 == plain) print process_id
      }'
}

agent_pid() {
  /bin/launchctl print "$SERVICE" 2>/dev/null |
    /usr/bin/awk '$1 == "pid" && $2 == "=" {print $3; exit}' || true
}

status_field() {
  /usr/bin/plutil -extract "$1" raw -o - "$SUPPORT/status.json" 2>/dev/null || true
}

status_matches_agent() {
  local pid
  pid="$(agent_pid)"
  [[ -n "$pid" && "$pid" == "$(status_field processIdentifier)" ]] && kill -0 "$pid" 2>/dev/null
}
