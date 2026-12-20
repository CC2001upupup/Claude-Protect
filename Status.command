#!/bin/zsh
set -euo pipefail
package_directory="${0:A:h}"
source "$package_directory/lib/common.zsh"
if /bin/launchctl print "$GUARD_DOMAIN/$GUARD_LABEL" >/dev/null 2>&1; then
    service_state=$(/bin/launchctl print "$GUARD_DOMAIN/$GUARD_LABEL" 2>/dev/null | /usr/bin/awk '$1 == "state" && $2 == "=" && !seen++ { print $3 }')
    print -r -- "The macOS service state is ${service_state:-unknown}."
else
    print -r -- 'The background service is not loaded.'
fi
if [[ ! -x "$GUARD_DIRECTORY/claude-proxy-guard" || ! -f "$GUARD_DIRECTORY/settings.json" ]]; then
    print -u2 'Guard is not installed. Run ./Install.command --check to check the local configuration.'
    exit 1
fi
report=$("$GUARD_DIRECTORY/claude-proxy-guard" --config "$GUARD_DIRECTORY/settings.json" --status)
print -r -- "$report"
field() { print -r -- "$report" | /usr/bin/plutil -extract "$1" raw -o - - 2>/dev/null || true; }
print -r -- "$(field explanation) ($(field decision))"
if [[ "$(field actionMode)" == alert-only ]]; then
    print -r -- 'In alert-only mode Guard sends notifications and leaves Claude running when protection fails.'
fi
print -r -- 'connectivityEnabled=false means remote node checks are paused.'
print -r -- 'The JSON above is a snapshot. The daemon uses repeated checks. See its log for decisions.'
log_file="$GUARD_DIRECTORY/guard.log"
if [[ -f "$log_file" ]]; then
    print -r -- "Last 10 lines of $log_file"
    /usr/bin/tail -n 10 "$log_file"
else
    print -r -- "No log has been written yet at $log_file"
fi
