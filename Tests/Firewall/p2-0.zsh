#!/bin/zsh
# P2-0 checks whether PF can block traffic on a physical interface. Only the supplied test addresses are blocked.
# Usage: sudo zsh Tests/Firewall/p2-0.zsh <interface> <IPv4 or -> <IPv6 or -> <TCP port>
# Use an address you control with a TCP service such as SSH. Never use a Claude or proxy node address.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin LC_ALL=C
(( EUID == 0 && $# == 4 )) && [[ -n "${SUDO_USER:-}" ]] || { /usr/bin/sed -n '2,4p' "$0"; exit 1; }
here="${0:A:h}"; tool="${here:h:h}/firewall/claude-guard-firewall"
interface="$1"; v4="$2"; v6="$3"; port="$4"
addresses=(); [[ "$v4" == - ]] || addresses+=("$v4"); [[ "$v6" == - ]] || addresses+=("$v6")
(( $#addresses )) && [[ "$port" == <1-65535> ]] || { print -u2 'Provide at least one address and a valid port.'; exit 1; }
for address in $addresses; do
    [[ "$address" != 160.79.* && "$address" != 2607:6bc0:* ]] || { print -u2 'Do not use Claude addresses for testing.'; exit 1; }
done
work=$(mktemp -d /tmp/claude-guard-p20.XXXXXXXX); chmod 755 "$work"
logs="$here/logs"; [[ -d "$logs" ]] || { mkdir -p "$logs"; chown "$SUDO_USER" "$logs"; }
results="$logs/p2-0-$(date +%Y%m%d-%H%M%S).txt"
raw="${results%.txt}-raw.txt"
watchdog=''; capture=''; held=()
cleanup() {
    local code=$?
    [[ -z "$capture" ]] || kill "$capture" 2>/dev/null || true
    for job in $held; do kill "$job" 2>/dev/null || true; done
    "$tool" off || print -u2 "Could not remove the rules. Run sudo \"$tool\" off manually."
    if [[ -n "$watchdog" ]]; then
        local timer=$(pgrep -P "$watchdog")
        kill "$watchdog" ${=timer} 2>/dev/null || true
    fi
    rm -rf "$work"
    for file in "$results" "$raw"; do [[ ! -e "$file" ]] || chown "$SUDO_USER" "$file"; done
    exit $code
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

as_user() { sudo -u "$SUDO_USER" "$@"; }
# Count packets sent to the specified address on this interface during the action.
sent() {
    local address="$1"; shift
    tcpdump -l -nn -i "$interface" dst host "$address" > "$work/capture" 2> "$work/capture.err" &
    capture=$!
    sleep 1
    kill -0 "$capture" 2>/dev/null || { print -u2 'Packet capture did not start.'; cat "$work/capture.err" >&2; exit 1; }
    "$@" > "$work/output" 2>&1 < /dev/null || true
    sleep 1
    kill -TERM "$capture"; wait "$capture" 2>/dev/null || true; capture=''
    {
        print -r -- "=== $phase | ${label:-} $address"
        cat "$work/capture"
        print -r -- '--- tcpdump'; cat "$work/capture.err"
        print -r -- '--- Program output'; head -c 2000 "$work/output" | tr -d '\000'; print
    } >> "$raw"
    # Count only IP packets. Keep other records such as ARP in the raw capture.
    grep -cE '^[0-9:.]+ IP6? ' "$work/capture" || true
}
url() { [[ "$1" == *:* ]] && print -r -- "http://[$1]:$port/" || print -r -- "http://$1:$port/"; }
run_case() {
    local name="$1" address="$2"
    case "$name" in
        # Send nothing for the baseline. A nonzero count indicates unrelated traffic.
        blank) sleep 3 ;;
        python-tcp) as_user /usr/bin/python3 "$work/probe.py" tcp "$address" "$port" "$interface" ;;
        python-udp) as_user /usr/bin/python3 "$work/probe.py" udp "$address" "$port" "$interface" ;;
        curl) as_user curl -s -o /dev/null -m 3 --noproxy '*' --interface "$interface" "$(url "$address")" ;;
        curl-root) curl -s -o /dev/null -m 3 --noproxy '*' --interface "$interface" "$(url "$address")" ;;
        # Use system routing without binding an interface. IPv6 may leave via the physical interface.
        curl-route) as_user curl -s -o /dev/null -m 3 --noproxy '*' "$(url "$address")" ;;
        node-route) as_user node -e 'const s=require("net").connect(+process.argv[2],process.argv[1]);s.on("error",()=>{});s.on("connect",()=>s.destroy());setTimeout(()=>process.exit(),3000)' "$address" "$port" ;;
    esac
}
cp "$here/probe.py" "$work/"; chmod 644 "$work/probe.py"
typeset -A before during after
tests=()
for address in $addresses; do
    for name in blank python-tcp python-udp curl curl-root; do tests+=("$name $address"); done
    if [[ "$address" == *:* ]]; then
        tests+=("curl-route $address"); command -v node >/dev/null && tests+=("node-route $address")
    fi
done
measure() { local key phase="$1" label; for key in $tests; do label="${key% *}"; eval "$1[\$key]=\$(sent \"\${key#* }\" run_case \"\${key% *}\" \"\${key#* }\")"; done; }

phase=''; label=''
print '1/4 Check whether each traffic type leaves the interface without the rules'
measure before
typeset -A pipe
for address in $addresses; do
    index=$(( $#held + 1 )); mkfifo "$work/in$index"
    as_user /usr/bin/python3 "$work/probe.py" held "$address" "$port" "$interface" < "$work/in$index" > "$work/held$index" 2>&1 &
    held+=($!); exec {descriptor}> "$work/in$index"; pipe[$address]=$descriptor
done
sleep 3
print '2/4 Load test rules with automatic removal after five minutes'
nohup /bin/sh -c "sleep 300; '$tool' off" >/dev/null 2>&1 &
watchdog=$!
"$tool" test $addresses
record_pf() {
    {
        print -r -- "=== PF $1"
        pfctl -s info 2>/dev/null | head -3
        print -r -- '--- Main rules'; pfctl -s rules 2>/dev/null
        print -r -- '--- Test rules and counters'; pfctl -a com.apple/900.claude-guard -v -s rules 2>/dev/null | grep -A2 -F " on $interface "
    } >> "$raw" || true
}
record_pf 'After loading'
print '3/4 Repeat the same traffic with the rules loaded'
measure during
index=0
for address in $addresses; do
    index=$((index + 1)); key="held-connection $address"
    if [[ "$(head -1 "$work/held$index" 2>/dev/null)" == READY ]]; then
        before[$key]=1; tests+=("$key")
        poke() { print -u ${pipe[$address]} go; sleep 4; }
        phase=during; label=held; during[$key]=$(sent "$address" poke); after[$key]=-
    else
        before[$key]=0; during[$key]=-; after[$key]=-; tests+=("$key")
    fi
done
record_pf 'After testing'
print '4/4 Check that traffic resumes after rule removal'
"$tool" off >/dev/null
saved=($tests); tests=(${tests:#held-connection*}); measure after; tests=($saved)

failed=0; unknown=0
{
    print "P2-0 $(date '+%F %T'), macOS $(sw_vers -productVersion), interface $interface"
    print 'Test | Packets before | During | After removal | Result'
    for key in $tests; do
        if [[ "$key" == blank* ]]; then
            if [[ "${before[$key]}${during[$key]}${after[$key]}" == 000 ]]; then verdict='OK — no unrelated traffic'
            else verdict='UNKNOWN — unrelated traffic makes the other counts unreliable'; unknown=1; fi
        elif [[ "${before[$key]}" == 0 ]]; then verdict='UNKNOWN — no baseline packets'; unknown=1
        elif [[ "${during[$key]}" != 0 ]]; then verdict='FAIL — packets still left the interface'; failed=1
        elif [[ "${after[$key]}" == 0 ]]; then verdict='FAIL — traffic did not resume after removal'; failed=1
        else verdict='PASS'; fi
        print -r -- "$key | ${before[$key]} | ${during[$key]} | ${after[$key]} | $verdict"
    done
    print 'Desktop, browsers, Tailscale coexistence, sleep and wake, and restart require separate tests.'
} > "$results"
cat "$results"
print -r -- "Raw packet capture saved to $raw"
(( !failed && !unknown ))
