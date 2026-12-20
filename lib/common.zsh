GUARD_LABEL='local.claude-proxy-guard'
GUARD_DIRECTORY="$HOME/Library/Application Support/ClaudeProxyGuard"
GUARD_AGENT="$HOME/Library/LaunchAgents/$GUARD_LABEL.plist"
GUARD_DOMAIN="gui/$(/usr/bin/id -u)"

# Move the installation and launch agent into a dated folder so they can be recovered.
guard_retire_installation() {
    local base retired suffix=0
    base="${GUARD_DIRECTORY}-disabled-$(/bin/date +%Y%m%d-%H%M%S)"
    retired="$base"
    while [[ -e "$retired" || -L "$retired" ]]; do
        suffix=$((suffix + 1))
        retired="$base-$suffix"
    done
    if [[ -d "$GUARD_DIRECTORY" && ! -L "$GUARD_DIRECTORY" ]]; then
        /bin/mv "$GUARD_DIRECTORY" "$retired" || return 1
    else
        /bin/mkdir -m 700 "$retired" || return 1
    fi
    if [[ -f "$GUARD_AGENT" && ! -L "$GUARD_AGENT" ]]; then
        /bin/mv "$GUARD_AGENT" "$retired/" || return 1
    fi
    print -r -- "$retired"
}

guard_build() {
    local project="$1" output="$2" build_directory="${2:h}/build" built_version
    /usr/bin/xcrun swift build -c release --package-path "$project" --scratch-path "$build_directory" \
        --product claude-proxy-guard || return 1
    /bin/cp "$build_directory/release/claude-proxy-guard" "$output" || return 1
    /usr/bin/codesign --force --sign - --identifier "$GUARD_LABEL" "$output" || return 1
    /usr/bin/codesign --verify --strict "$output" || return 1
    built_version=$("$output" --version) || return 1
    [[ "$built_version" == "$(/bin/cat "$project/VERSION")" ]] || {
        print -u2 'The built version does not match the VERSION file.'
        return 1
    }
    "$output" --self-test || return 1
}

# Use the new binary for a read-only check of the current proxy state.
guard_require_protected() {
    local binary="$1" settings="$2" report="$3" decision pin detail binding warning offline selection
    "$binary" --config "$settings" --status > "$report" || return 1
    decision=$(/usr/bin/plutil -extract decision raw -o - "$report") || return 1
    pin=$(/usr/bin/plutil -extract pinnedCheck raw -o - "$report" 2>/dev/null) || pin=''
    binding=$(/usr/bin/plutil -extract listenerCheck raw -o - "$report" 2>/dev/null) || binding=''
    warning=$(/usr/bin/plutil -extract warning raw -o - "$report" 2>/dev/null) || warning=''
    offline=$(/usr/bin/plutil -extract offlineReason raw -o - "$report" 2>/dev/null) || offline=''
    selection=$(/usr/bin/plutil -extract pinnedSelection raw -o - "$report" 2>/dev/null) || selection=''
    if [[ -z "$warning" && -z "$offline" && -n "$selection" && "$selection" != (REJECT|not-verified) ]]; then
        if [[ "$decision" == protected && "$pin" == ok && "$binding" == verified ]]; then
            print -r -- 'An existing connection verified the dedicated listener binding.'
            return 0
        fi
        # Without a connection, report only the static checks. Do not generate probe traffic.
        if [[ "$decision" == configured-awaiting-connection && "$pin" == awaiting-connection && "$binding" == awaiting-connection ]]; then
            print -r -- 'The node, rules, TUN and port ownership passed their checks. Waiting for a connection to verify the dedicated listener binding.'
            print -r -- 'Guard checks the binding when it observes a connection on that port. It warns about browsers and leaves them open.'
            return 0
        fi
    fi
    detail=$(/usr/bin/plutil -extract verificationDetail raw -o - "$report" 2>/dev/null) || detail=''
    # When only the node is unavailable, the generic explanation can say the checks passed.
    # Report that case separately and preserve other failures below.
    [[ -z "$warning" && "$decision" == (configured-awaiting-connection|protected-offline) ]] && case "$offline" in
        selector-reject)
            print -u2 'Check failed. The dedicated group selected REJECT. Traffic routed through it is blocked. Choose a node in Clash Verge.'
            return 1 ;;
        node-reported-offline)
            print -u2 -r -- "Check failed. Clash reports node ${selection} is offline. Choose another node or retry when it recovers."
            return 1 ;;
    esac
    print -u2 -r -- "Check failed. $(/usr/bin/plutil -extract explanation raw -o - "$report") ($decision${pin:+, $pin}${detail:+, $detail})"
    print -u2 -r -- "Dedicated listener verification returned ${binding:-unknown}${warning:+ with warning $warning}."
    [[ "$offline" == selector-reject ]] && print -u2 'REJECT is selected in the dedicated group. Choose a node in Clash Verge.'
    [[ "$detail" == listener:outdated-clash-script ]] && print -u2 'The active rules still use an older Clash script. Update to the bundled Claude-Clash/clash-verge.js.'
    print -u2 'Check Rule mode, TUN, the dedicated listener and group, node names and routing rules in Clash Verge. Use the matching Clash script.'
    return 1
}

guard_is_running() {
    /bin/launchctl print "$GUARD_DOMAIN/$GUARD_LABEL" 2>/dev/null | /usr/bin/grep 'state = running' >/dev/null
}

guard_wait_running() {
    local attempt
    for attempt in {1..$1}; do
        if guard_is_running; then
            # A process that crashes at startup can briefly appear to be running. Check again after a delay.
            /bin/sleep 2
            guard_is_running && return 0
        fi
        /bin/sleep 1
    done
    return 1
}

guard_write_agent() {
    local destination="$1"
    local directory="$2"
    printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict/></plist>' > "$destination"
    /usr/bin/plutil -insert Label -string "$GUARD_LABEL" "$destination"
    /usr/bin/plutil -insert ProgramArguments -json '[]' "$destination"
    /usr/bin/plutil -insert ProgramArguments.0 -string "$directory/claude-proxy-guard" "$destination"
    /usr/bin/plutil -insert ProgramArguments.1 -string '--config' "$destination"
    /usr/bin/plutil -insert ProgramArguments.2 -string "$directory/settings.json" "$destination"
    /usr/bin/plutil -insert RunAtLoad -bool true "$destination"
    /usr/bin/plutil -insert KeepAlive -bool true "$destination"
    /usr/bin/plutil -insert ThrottleInterval -integer 3 "$destination"
    /usr/bin/plutil -insert ProcessType -string Background "$destination"
    /usr/bin/plutil -insert LimitLoadToSessionType -string Aqua "$destination"
    /usr/bin/plutil -insert StandardOutPath -string "$directory/stdout.log" "$destination"
    /usr/bin/plutil -insert StandardErrorPath -string "$directory/stderr.log" "$destination"
    /usr/bin/plutil -insert Umask -integer 63 "$destination"
    /usr/bin/plutil -lint -s "$destination"
}

guard_agent_is_ours() {
    [[ -f "$GUARD_AGENT" && ! -L "$GUARD_AGENT" ]] || return 1
    local actual_label actual_binary
    actual_label=$(/usr/bin/plutil -extract Label raw -o - "$GUARD_AGENT") || return 1
    actual_binary=$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$GUARD_AGENT") || return 1
    [[ "$actual_label" == "$GUARD_LABEL" && "$actual_binary" == "$GUARD_DIRECTORY/claude-proxy-guard" ]]
}

guard_loaded_service_is_ours() {
    local line
    while IFS= read -r line; do
        if [[ "$line" == *'program = '* ]]; then
            [[ "${line#*program = }" == "$GUARD_DIRECTORY/claude-proxy-guard" ]]
            return $?
        fi
    done < <(/bin/launchctl print "$GUARD_DOMAIN/$GUARD_LABEL" 2>/dev/null)
    return 1
}


guard_prepare_settings() {
    local input_file="$1" output_file="$2" socket_path user_temp candidate
    /bin/cp "$input_file" "$output_file" || return 1
    socket_path=$(/usr/bin/plutil -extract socketPath raw -o - "$output_file") || return 1
    if [[ "$socket_path" == auto ]]; then
        user_temp=$(/usr/bin/getconf DARWIN_USER_TEMP_DIR) || return 1
        for candidate in "/var/run/clash-verge-service/users/$(/usr/bin/id -u)/verge-mihomo.sock" \
                         "${user_temp%/}/verge-mihomo.sock" \
                         '/tmp/verge/verge-mihomo.sock'; do
            if [[ -S "$candidate" ]]; then
                /usr/bin/plutil -replace socketPath -string "$candidate" "$output_file"
                return $?
            fi
        done
        print -u2 'Could not find the Clash Verge control socket. Start Clash Verge or set socketPath in the local settings.json.'
        return 1
    fi
}
