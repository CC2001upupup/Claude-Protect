#!/bin/zsh
# P2-1, part 2. With live rules loaded, change Clash settings manually to check whether direct connections are blocked.
# Usage: sudo zsh Tests/Firewall/p2-1-fault.zsh <interface such as en1>
# Quit all Claude apps first. The script only reads Clash state and removes the rules after 30 minutes.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
interface="${1:-}"
(( EUID == 0 )) && [[ -n "${SUDO_USER:-}" && "$interface" == en<-> ]] || { sed -n '2,4p' "$0"; exit 1; }
tool="${0:A:h:h:h}/firewall/claude-guard-firewall"
socket="/var/run/clash-verge-service/users/$(id -u "$SUDO_USER")/verge-mihomo.sock"
work=$(mktemp -d /tmp/claude-guard-p21.XXXXXXXX); chmod 755 "$work"
logs="${0:A:h}/logs"; [[ -d "$logs" ]] || { mkdir -p "$logs"; chown "$SUDO_USER" "$logs"; }
results="$logs/p2-1-fault-$(date +%Y%m%d-%H%M%S).txt"
raw="${results%.txt}-raw.txt"
watchdog=''; loaded=0; capture=''; failed=0; unknown=0
cleanup() {
    local code=$? timer file
    [[ -z "$capture" ]] || kill "$capture" 2>/dev/null || true
    (( !loaded )) || "$tool" off || print -u2 "Could not remove the rules. Run sudo \"$tool\" off manually."
    if [[ -n "$watchdog" ]]; then timer=$(pgrep -P "$watchdog" || true); kill "$watchdog" ${=timer} 2>/dev/null || true; fi
    for file in "$results" "$raw"; do [[ ! -e "$file" ]] || chown "$SUDO_USER" "$file"; done
    rm -rf "$work"
    (( code == 0 )) || print 'Confirm Clash is running in Rule mode with TUN enabled.'
    exit $code
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

say() { print -r -- "$1" | tee -a "$results"; }
# Print the mode and TUN state, or offline if the core is unavailable.
clash() {
    local json
    json=$(curl -s -m 3 --unix-socket "$socket" http://localhost/configs 2>/dev/null) || { print offline; return; }
    print -r -- "$json" > "$work/configs"
    print -r -- "$(plutil -extract mode raw -o - "$work/configs") $(plutil -extract tun.enable raw -o - "$work/configs")"
}
wait_for() {
    print -r -- "→ $2"
    while [[ "$(clash)" != "$1" ]]; do sleep 1; done
    sleep 3
}
blocked() { "$tool" status | awk '/^Blocked packets: / { print $3 }'; }
as_user() { sudo -u "$SUDO_USER" "$@"; }
# Probe fixed IPs in the Claude ranges without sending a domain. Blocked packets should never reach the interface.
attempt() {
    local name="$1" before after sent verdict; shift
    before=$(blocked)
    tcpdump -l -nn -i "$interface" 'dst net 160.79.104.0/23 or dst net 2607:6bc0::/48' > "$work/capture" 2> "$work/capture.err" &
    capture=$!
    sleep 1
    kill -0 "$capture" 2>/dev/null || { cat "$work/capture.err" >&2; print -u2 'Packet capture did not start.'; exit 1; }
    "$@" > "$work/output" 2>&1 || true
    sleep 1
    kill -TERM "$capture"; wait "$capture" 2>/dev/null || true; capture=''
    after=$(blocked)
    sent=$(grep -cE '^[0-9:.]+ IP6? ' "$work/capture" || true)
    { print -r -- "=== $name"; cat "$work/capture" "$work/capture.err" "$work/output"; print; } >> "$raw"
    if (( sent > 0 )); then verdict='FAIL — packets left the interface'; failed=1
    elif (( after > before )); then verdict='PASS — packets blocked'
    else verdict='UNKNOWN — no direct connection attempt observed'; unknown=1; fi
    say "$name | sent $sent | blocked $((after - before)) | $verdict"
}
probe() { as_user curl -k -s -o /dev/null -m 4 "$@"; }
stage() {
    attempt "$1, IPv4, no proxy" probe --noproxy '*' https://160.79.104.10/
    attempt "$1, IPv6, no proxy" probe --noproxy '*' 'https://[2607:6bc0::10]/'
}

[[ "$(clash)" == 'rule true' ]] || { print -u2 'Start Clash in Rule mode with TUN enabled first.'; exit 1; }
if pgrep -x Claude >/dev/null || pgrep -x claude >/dev/null; then
    print 'Save your work, then quit Claude Desktop and all Claude Code sessions.'
    while pgrep -x Claude >/dev/null || pgrep -x claude >/dev/null; do sleep 1; done
fi
say "P2-1 fault test $(date '+%F %T'), macOS $(sw_vers -productVersion), interface $interface"
nohup /bin/sh -c "sleep 1800; '$tool' off" >/dev/null 2>&1 &
watchdog=$!
loaded=1
"$tool" on
say 'Test | Packets sent | Packets blocked by PF | Result'
attempt 'Clash running, IPv6, no proxy' probe --noproxy '*' 'https://[2607:6bc0::10]/'
wait_for 'direct true' '1/4 Switch Clash Verge to Direct mode.'
attempt 'Direct mode, IPv4, system proxy' probe -x http://127.0.0.1:7897 https://160.79.104.10/
stage 'Direct mode'
wait_for 'rule true' '2/4 Switch back to Rule mode.'
wait_for 'rule false' '3/4 Turn off TUN in Clash Verge.'
stage 'TUN off'
wait_for offline '4/4 Quit Clash Verge completely.'
stage 'Clash stopped'
say "Final rule status — $("$tool" status | head -1)"
"$tool" off; loaded=0
say 'This test excludes real Desktop and browser reconnects, DNS, network changes, sleep and wake, and restart.'
print 'Test complete. Reopen Clash Verge, select Rule mode and enable TUN before opening Claude.'
print -r -- "Results saved to $results"
(( !failed && !unknown ))
