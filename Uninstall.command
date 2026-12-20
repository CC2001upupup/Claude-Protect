#!/bin/zsh
set -euo pipefail
package_directory="${0:A:h}"
source "$package_directory/lib/common.zsh"

service_loaded=0
if /bin/launchctl print "$GUARD_DOMAIN/$GUARD_LABEL" >/dev/null 2>&1; then
    service_loaded=1
fi
if [[ ! -e "$GUARD_AGENT" && ! -L "$GUARD_AGENT" && ! -e "$GUARD_DIRECTORY" && ! -L "$GUARD_DIRECTORY" ]] && (( !service_loaded )); then
    print -r -- 'Claude-Guard is not installed.'
    exit 0
fi
recognized=0
if [[ -L "$GUARD_DIRECTORY" || -L "$GUARD_AGENT" ]]; then
    print -u2 'The existing paths or service configuration do not match Claude-Guard. No files were removed.'
    exit 1
fi
if [[ -e "$GUARD_AGENT" ]]; then
    guard_agent_is_ours && recognized=1
elif [[ -f "$GUARD_DIRECTORY/VERSION" && "$(/bin/cat "$GUARD_DIRECTORY/VERSION")" == (Claude-Guard|'Claude TUN Guard')' '* ]]; then
    recognized=1
elif (( service_loaded )) && guard_loaded_service_is_ours; then
    recognized=1
fi
if (( !recognized )); then
    print -u2 -r -- "Could not verify ownership. Left the files in $GUARD_DIRECTORY"
    exit 1
fi
if (( service_loaded )); then
    guard_loaded_service_is_ours || { print -u2 'A service with the same name points to another program. It was left running and unchanged.'; exit 1; }
    /bin/launchctl bootout "$GUARD_DOMAIN/$GUARD_LABEL"
fi
retired=$(guard_retire_installation)
print -r -- 'Claude-Guard has stopped monitoring Clash Verge. The background service and login item have been removed.'
print -r -- "The previous program, settings and logs are now in $retired"
print -r -- 'You can delete that folder once you no longer need it.'
