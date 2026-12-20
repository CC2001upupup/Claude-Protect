#!/bin/zsh
set -euo pipefail
umask 077
package_directory="${0:A:h}"
source "$package_directory/lib/common.zsh"

# Double-clicking in Finder and --auto both run the full installer. Keep manual Guard-only setup available.
if (( $# == 0 )) || [[ "$1" == (--auto|--plan|--adspower|--help|-h) ]]; then
    /usr/bin/xcode-select -p >/dev/null 2>&1 || { print -u2 'Run xcode-select --install to install the Command Line Tools first.'; exit 1; }
    exec /usr/bin/python3 -I "$package_directory/lib/auto_install.py" "$@"
fi

check_only=0
upgrade=0
reset_settings=0
setup_dir=''
for argument in "$@"; do
    case "$argument" in
        --guard-only) ;;
        --setup-dir=*) setup_dir="${argument#*=}" ;;
        --check) check_only=1 ;;
        --upgrade) upgrade=1 ;;
        --reset-settings) reset_settings=1 ;;
        *)
            print -u2 -r -- "Unknown option $argument"
            print -u2 -r -- 'Usage: ./Install.command [--auto | --plan | --guard-only | --check | --upgrade [--reset-settings]]'
            print -u2 -r -- '  (no arguments)    Configure Clash and install or upgrade Guard (also works from Finder)'
            print -u2 -r -- '  --guard-only      Install Guard for the first time using your existing settings'
            print -u2 -r -- '  --check           Build and check without installing. Can be combined with --upgrade'
            print -u2 -r -- '  --upgrade         Upgrade Guard and keep settings and logs'
            print -u2 -r -- '  --reset-settings  Use settings.json from this directory during the upgrade'
            exit 1
            ;;
    esac
done
if (( reset_settings && !upgrade )); then
    print -u2 -r -- '--reset-settings requires --upgrade.'
    exit 1
fi

print -r -- "$(/bin/cat "$package_directory/VERSION")"
print -r -- 'Save your work. In enforce mode, Guard can quit monitored Claude processes when protection fails.'
[[ "$(/usr/bin/uname -s)" == Darwin ]] || { print -u2 'This installer requires macOS.'; exit 1; }
system_version=$(/usr/bin/sw_vers -productVersion)
machine_arch=$(/usr/bin/uname -m)
minimum_version=12
if [[ "$machine_arch" == x86_64 ]]; then
    minimum_version=14
elif [[ "$machine_arch" != arm64 ]]; then
    print -u2 -r -- "Unsupported processor architecture $machine_arch"
    exit 1
fi
(( ${system_version%%.*} >= minimum_version )) || { print -u2 -r -- "This processor requires macOS $minimum_version or later."; exit 1; }

service_loaded=0
if /bin/launchctl print "$GUARD_DOMAIN/$GUARD_LABEL" >/dev/null 2>&1; then
    service_loaded=1
fi
managed_files=(claude-proxy-guard settings.json VERSION ClaudeProxyGuard.swift)

if (( upgrade )); then
    # Upgrade only a verified installation. None of its managed files may be symlinks.
    if [[ ! -d "$GUARD_DIRECTORY" || -L "$GUARD_DIRECTORY" ]] || ! guard_agent_is_ours; then
        print -u2 'No Claude-Guard installation found to upgrade. Run ./Install.command without arguments to install it.'
        exit 1
    fi
    for name in $managed_files settings.json.bak guard.log; do
        if [[ -L "$GUARD_DIRECTORY/$name" ]]; then
            print -u2 -r -- "$name in the installation directory is a symbolic link. Nothing was changed."
            exit 1
        fi
    done
    if [[ ! -f "$GUARD_DIRECTORY/claude-proxy-guard" || ! -f "$GUARD_DIRECTORY/settings.json" ]]; then
        print -u2 'The current installation is incomplete. Run Uninstall.command before reinstalling.'
        exit 1
    fi
    if (( service_loaded )) && ! guard_loaded_service_is_ours; then
        print -u2 'A service with the same name points to another program. Nothing was changed.'
        exit 1
    fi
elif (( !check_only )); then
    if [[ -e "$GUARD_DIRECTORY" || -L "$GUARD_DIRECTORY" || -e "$GUARD_AGENT" || -L "$GUARD_AGENT" ]] || (( service_loaded )); then
        print -u2 'The installation directory or service already exists. Run ./Install.command --upgrade to upgrade Guard.'
        exit 1
    fi
fi

settings_source="$package_directory/settings.json"
if (( upgrade && !reset_settings )); then
    settings_source="$GUARD_DIRECTORY/settings.json"
fi
if [[ -n "$setup_dir" ]]; then
    [[ -d "$setup_dir" && -O "$setup_dir" && ! -L "$setup_dir" &&
       "$(/usr/bin/stat -f '%Lp' "$setup_dir")" == 700 ]] || exit 1
    for staged in "$setup_dir/settings.json" "$setup_dir/claude-proxy-guard"; do
        [[ -f "$staged" && -O "$staged" && ! -L "$staged" ]] || exit 1
    done
    settings_source="$setup_dir/settings.json"
fi
[[ -f "$settings_source" ]] || { print -u2 'Copy settings.example.json to settings.json and enter the exact node names from your subscription.'; exit 1; }
if /usr/bin/grep -q 'REPLACE_WITH_' "$settings_source"; then
    print -u2 'Enter real node names in settings.json and remove unused placeholders.'
    exit 1
fi

temporary_directory=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/claude-guard.XXXXXXXX")
change_started=0
change_completed=0

# Stage the file in the same directory and rename it to avoid partial writes.
place() {
    local source="$1" name="$2" mode="$3"
    /bin/cp "$source" "$GUARD_DIRECTORY/$name.new" &&
        /bin/chmod "$mode" "$GUARD_DIRECTORY/$name.new" &&
        /bin/mv -f "$GUARD_DIRECTORY/$name.new" "$GUARD_DIRECTORY/$name"
}

restart_service() {
    if /bin/launchctl print "$GUARD_DOMAIN/$GUARD_LABEL" >/dev/null 2>&1; then
        /bin/launchctl kickstart -k "$GUARD_DOMAIN/$GUARD_LABEL"
    else
        /bin/launchctl bootstrap "$GUARD_DOMAIN" "$GUARD_AGENT"
    fi
}

cleanup() {
    local exit_code=$?
    if (( change_started && !change_completed )); then
        if (( upgrade )); then
            for name in $managed_files; do
                if [[ -f "$temporary_directory/previous/$name" ]]; then
                    place "$temporary_directory/previous/$name" "$name" 600 ||
                        print -u2 -r -- "Could not restore $name. Check $GUARD_DIRECTORY"
                fi
            done
            /bin/chmod 700 "$GUARD_DIRECTORY/claude-proxy-guard"
            if [[ -f "$temporary_directory/previous/settings.json.bak" ]]; then
                place "$temporary_directory/previous/settings.json.bak" settings.json.bak 600 ||
                    print -u2 'Could not restore the previous settings.json.bak.'
            else
                /bin/rm -f "$GUARD_DIRECTORY/settings.json.bak"
            fi
            if (( service_loaded )); then
                restart_service 2>/dev/null || print -u2 'Check whether the previous service can restart.'
            else
                /bin/launchctl bootout "$GUARD_DOMAIN/$GUARD_LABEL" 2>/dev/null || true
            fi
            print -u2 'Upgrade failed. Guard attempted to restore the previous program and settings. Run Status.command to check the service.'
        else
            /bin/launchctl bootout "$GUARD_DOMAIN/$GUARD_LABEL" 2>/dev/null || true
            retired=$(guard_retire_installation) || true
            print -u2 -r -- "Installation failed. The new service has been disabled. Files were moved to $retired"
        fi
    fi
    /bin/rm -rf "$temporary_directory"
    return "$exit_code"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

new_binary="$temporary_directory/claude-proxy-guard"
if [[ -n "$setup_dir" ]]; then
    # Automatic setup builds, signs and tests the binary in a private temporary directory before changing the network.
    /bin/cp "$setup_dir/claude-proxy-guard" "$new_binary"
    /usr/bin/codesign --verify --strict "$new_binary"
    [[ "$("$new_binary" --version)" == "$(/bin/cat "$package_directory/VERSION")" ]] || exit 1
else
    guard_build "$package_directory" "$new_binary" || exit 1
fi
"$new_binary" --config "$settings_source" --validate-config
# Keep existing settings and fill in only the new options.
"$new_binary" --config "$settings_source" --print-merged-settings > "$temporary_directory/merged.json"
guard_prepare_settings "$temporary_directory/merged.json" "$temporary_directory/settings.json" || exit 1
print -r -- "Loading settings from $settings_source"
action_mode=$(/usr/bin/plutil -extract action.mode raw -o - "$temporary_directory/settings.json")
cli_enabled=$(/usr/bin/plutil -extract targets.cli.enabled raw -o - "$temporary_directory/settings.json")
print -r -- '----------------------------------------'
if [[ "$action_mode" == alert-only ]]; then
    print -r -- 'Warning — alert-only mode is active.'
    print -r -- 'Guard will only send notifications when protection fails. Claude may keep sending unprotected traffic.'
    print -r -- 'Your configuration explicitly selects this mode. Set action.mode to enforce to quit Claude automatically.'
else
    print -r -- "Active mode is $action_mode (automatic quit, the default)."
    print -r -- 'Guard requests an immediate quit for direct traffic risks or persistent verification failures. Other failures use the configured countdown.'
    print -r -- 'Detection and shutdown take time. Some traffic may get through. Set action.mode to alert-only for notifications only.'
fi
print -r -- "Claude Code monitoring is $cli_enabled"
print -r -- '----------------------------------------'
guard_require_protected "$new_binary" "$temporary_directory/settings.json" "$temporary_directory/status.json" || exit 1
(guard_write_agent "$temporary_directory/agent.plist" "$GUARD_DIRECTORY")

verify_auto_install() {
    [[ -n "$setup_dir" ]] || return 0
    guard_require_protected "$GUARD_DIRECTORY/claude-proxy-guard" "$GUARD_DIRECTORY/settings.json" "$temporary_directory/status.json"
}

if (( check_only )); then
    print -r -- 'Checks passed. The program runs and the proxy and service configurations passed validation. No software was installed and no apps were closed.'
    exit 0
fi

if (( upgrade )); then
    /bin/mkdir "$temporary_directory/previous"
    for name in $managed_files settings.json.bak; do
        if [[ -f "$GUARD_DIRECTORY/$name" ]]; then
            /bin/cp -p "$GUARD_DIRECTORY/$name" "$temporary_directory/previous/$name"
        fi
    done
    change_started=1
    # In zsh, errexit alone can skip the EXIT rollback when a function returns 1 directly.
    place "$temporary_directory/previous/settings.json" settings.json.bak 600 || exit 1
    place "$new_binary" claude-proxy-guard 700 || exit 1
    place "$temporary_directory/settings.json" settings.json 600 || exit 1
    place "$package_directory/VERSION" VERSION 600 || exit 1
    # Clean up the obsolete 1.x source copy with the temporary directory.
    if [[ -f "$GUARD_DIRECTORY/ClaudeProxyGuard.swift" ]]; then
        /bin/mv -f "$GUARD_DIRECTORY/ClaudeProxyGuard.swift" "$temporary_directory/previous/"
    fi
    restart_service || exit 1
    guard_wait_running 30 || { print -u2 'The new version failed to start.'; exit 1; }
    verify_auto_install || exit 1
    change_completed=1
    print -r -- 'Upgrade complete. Settings and logs were kept and the service restarted.'
    print -r -- "The previous settings are backed up at $GUARD_DIRECTORY/settings.json.bak"
    exit 0
fi

/bin/mkdir -p "$HOME/Library/LaunchAgents"
/bin/mkdir -m 700 "$GUARD_DIRECTORY"
change_started=1
place "$new_binary" claude-proxy-guard 700 || exit 1
place "$temporary_directory/settings.json" settings.json 600 || exit 1
place "$package_directory/VERSION" VERSION 600 || exit 1
/bin/cp "$temporary_directory/agent.plist" "$GUARD_AGENT"
/bin/chmod 600 "$GUARD_AGENT"
/bin/launchctl bootstrap "$GUARD_DOMAIN" "$GUARD_AGENT"
guard_wait_running 90 || { print -u2 'The background service failed to start.'; exit 1; }
verify_auto_install || exit 1
change_completed=1
print -r -- 'Installation complete. Monitoring is active and will start automatically at login.'
print -r -- 'To stop monitoring, run Uninstall.command in this folder.'
