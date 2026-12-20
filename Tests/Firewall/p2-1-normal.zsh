#!/bin/zsh
# P2-1, part 1. Load live rules briefly while Clash runs normally and check everyday traffic.
# Usage: sudo zsh Tests/Firewall/p2-1-normal.zsh [minutes, default 5]
# No simulated failures or direct Claude probes. Remove rules on exit, interruption or timeout.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
minutes="${1:-5}"
(( EUID == 0 )) && [[ -n "${SUDO_USER:-}" && "$minutes" == <1-30> ]] || { sed -n '2,4p' "$0"; exit 1; }
tool="${0:A:h:h:h}/firewall/claude-guard-firewall"
anchor='com.apple/900.claude-guard'
logs="${0:A:h}/logs"; [[ -d "$logs" ]] || { mkdir -p "$logs"; chown "$SUDO_USER" "$logs"; }
results="$logs/p2-1-$(date +%Y%m%d-%H%M%S).txt"
watchdog=''; failed=0; loaded=0
cleanup() {
    local code=$? timer
    (( !loaded )) || "$tool" off || print -u2 "Could not remove the rules. Run sudo \"$tool\" off manually."
    if [[ -n "$watchdog" ]]; then timer=$(pgrep -P "$watchdog" || true); kill "$watchdog" ${=timer} 2>/dev/null || true; fi
    [[ ! -e "$results" ]] || chown "$SUDO_USER" "$results"
    exit $code
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

say() { print -r -- "$1" | tee -a "$results"; }
check() { if "${@:2}" >/dev/null 2>&1; then say "PASS | $1"; else say "FAIL | $1"; failed=1; fi; }
# Access through the Clash system proxy. Any HTTP status code confirms connectivity.
proxied() { [[ "$(sudo -u "$SUDO_USER" curl -s -o /dev/null -m 15 -x http://127.0.0.1:7897 -w '%{http_code}' "$1")" == <100-599> ]]; }
direct6() { sudo -u "$SUDO_USER" curl -6 -s -o /dev/null -m 10 --noproxy '*' https://mirrors.tuna.tsinghua.edu.cn/; }
in_table() { pfctl -a "$anchor" -t claude_guard -T test "$1"; }
not_in_table() { ! in_table "$1"; }
everyday() {
    check "$1 — claude.ai via proxy" proxied https://claude.ai/
    check "$1 — api.anthropic.com via proxy" proxied https://api.anthropic.com/
    check "$1 — direct IPv6 to an unrelated site" direct6
}

say "P2-1 normal operation $(date '+%F %T'), macOS $(sw_vers -productVersion), $minutes min"
everyday 'Before loading'
(( !failed )) || { say 'A baseline check failed. No rules were loaded.'; exit 1; }
nohup /bin/sh -c "sleep $((minutes * 60 + 120)); '$tool' off" >/dev/null 2>&1 &
watchdog=$!
loaded=1
"$tool" on
# Check only the rule table. Send no packets to these addresses.
for address in 160.79.104.10 2607:6bc0::10; do check "Block table includes $address" in_table "$address"; done
for address in 1.1.1.1 2402:f000:1:400::2; do check "Block table excludes $address" not_in_table "$address"; done
everyday 'After loading'
print "Rules are active and will be removed in $minutes min. Use Claude, browsers, SSH and Tailscale normally and watch for issues."
for (( second = 0; second < minutes * 60; second += 5 )); do
    "$tool" status >/dev/null || { say "FAIL | Rules became inactive after $second seconds"; failed=1; break; }
    sleep 5
done
everyday 'Before removal'
say "$("$tool" status | tail -1)"
"$tool" off; loaded=0
everyday 'After removal'
say 'This test excludes Clash shutdown, TUN off, Direct mode, network changes, sleep and wake, and restart.'
print -r -- "Results saved to $results"
(( !failed ))
