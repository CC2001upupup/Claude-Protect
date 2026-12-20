#!/bin/zsh
# Exercise the firewall with stand-in commands, without privileges or changes to the running PF instance.
# Passing here does not prove that PF blocks live traffic. That requires Tests/Firewall/p2-0.zsh.
set -euo pipefail
(( EUID != 0 )) || { print -u2 'Run the offline tests as a regular user.'; exit 1; }
root="${0:A:h:h:h}"
tool="$root/firewall/claude-guard-firewall"
work=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/claude-guard-fw-test.XXXXXXXX")
trap '/bin/rm -rf "$work"' EXIT
export CLAUDE_GUARD_FW_TEST="$work"
mkdir -p "$work/var/run" "$work/Library/LaunchDaemons" "$work/Library/Application Support"

cat > "$work/pfctl" <<'S'
#!/bin/zsh
d="${0:A:h}"
print -r -- "$*" >> "$d/calls"
[[ ! -e "$d/fail-load" || "$*" != '-a com.apple/900.claude-guard -f '* ]] || exit 1
case "$*" in
    '-n '*) /sbin/pfctl "$@" ;;
    '-a com.apple/900.claude-guard -f '*) cp "${@[-1]}" "$d/loaded" ;;
    '-a com.apple/900.claude-guard -s rules'|'-a com.apple/900.claude-guard -v -s rules') [[ ! -e "$d/loaded" ]] || grep '^block' "$d/loaded" ;;
    '-a com.apple/900.claude-guard -F rules') rm -f "$d/loaded" ;;
    '-a com.apple/900.claude-guard -t claude_guard -T kill') ;;
    '-E') [[ ! -e "$d/fail-enable" ]] || exit 1; touch "$d/enabled"; print -u2 'pf enabled'; print -u2 'Token : 12345' ;;
    '-X 12345') rm -f "$d/enabled" ;;
    '-k 0.0.0.0/0 -k 160.79.104.0/23'|'-k ::/0 -k 2607:6bc0::/48'|'-k 0.0.0.0/0 -k 192.0.2.10'|'-k ::/0 -k 2001:db8::10') [[ ! -e "$d/fail-states" ]] ;;
    '-s info') [[ -e "$d/enabled" ]] && print 'Status: Enabled for 0 days' || print 'Status: Disabled' ;;
    *) print -u2 "Unexpected pfctl invocation: $*"; print -r -- "$*" >> "$d/unexpected"; exit 9 ;;
esac
S
cat > "$work/netstat" <<'S'
#!/bin/zsh
cat "${0:A:h}/connections"
S
cat > "$work/ifconfig" <<'S'
#!/bin/zsh
print 'lo0: flags=8049<UP,LOOPBACK> mtu 16384
\tinet 127.0.0.1 netmask 0xff000000
\tinet6 ::1 prefixlen 128
en1: flags=8863<UP,BROADCAST> mtu 1500
\tinet6 2001:db8::1 prefixlen 64 autoconf secured
\tinet 192.168.1.2 netmask 0xffffff00 broadcast 192.168.1.255
utun5: flags=8051<UP,POINTOPOINT> mtu 9000
\tinet 172.19.0.1 --> 172.19.0.1 netmask 0xfffffffc
\tinet6 fdfe:dcba:9876::1 prefixlen 126'
S
cat > "$work/launchctl" <<'S'
#!/bin/zsh
d="${0:A:h}"
case "$1" in
    bootstrap) [[ ! -e "$d/fail-bootstrap" ]] || exit 5; touch "$d/service" ;;
    bootout) rm -f "$d/service" ;;
    print) [[ -e "$d/service" ]] ;;
esac
S
chmod +x "$work/pfctl" "$work/ifconfig" "$work/netstat" "$work/launchctl"
# Connections via TUN and connections to proxy nodes are expected.
clean='tcp4 0 0 198.18.0.1.5000 160.79.104.10.443 ESTABLISHED
tcp4 0 0 192.168.1.2.5001 203.0.113.9.443 ESTABLISHED
tcp4 0 0 172.19.0.1.5005 160.79.104.10.443 ESTABLISHED
tcp6 0 0 fdfe:dcba:9876::1.5006 2607:6bc0::10.443 ESTABLISHED
tcp6 0 0 ::1.5007 2607:6bc0::10.443 ESTABLISHED
tcp4 0 0 192.168.1.2.5002 160.79.106.10.443 ESTABLISHED'
print -r -- "$clean" > "$work/connections"

count=0
expect() { count=$((count + 1)); if ! eval "$2"; then print -u2 "FAIL $1"; exit 1; fi; }
refuse() { count=$((count + 1)); if "$tool" "${@:2}" >/dev/null 2>&1; then print -u2 "FAIL $1"; exit 1; fi; }
gone='[[ ! -e "$work/loaded" && ! -e "$work/enabled" && ! -s "$work/var/run/claude-guard-firewall.token" ]]'

"$tool" rules > "$work/rules"
/sbin/pfctl -nvf "$work/rules" > "$work/parsed" 2>/dev/null
expect 'The rule file parses and contains only block rules' '[[ $(grep -c "^block" "$work/parsed") == $(grep -vc "^table\|^$" "$work/parsed") ]]'
expect 'Excludes utun and lo0' '! grep -qE "utun|lo0" "$work/parsed"'
expect 'Covers en1 and a later en31 adapter' 'grep -q "on en1 " "$work/parsed" && grep -q "on en31 " "$work/parsed"'
expect 'Contains only the two expected ranges' 'grep -q "{ 160.79.104.0/23 2607:6bc0::/48 }" "$work/parsed"'

expect 'Check validates without loading rules' '"$tool" check >/dev/null && [[ ! -e "$work/loaded" ]]'
for line in 'tcp4 0 0 192.168.1.2.5003 160.79.105.10.443 ESTABLISHED' 'tcp6 0 0 2001:db8::1.5004 2607:6bc0::10.443 ESTABLISHED' \
            'tcp4 0 0 172.19.0.9.5008 160.79.104.10.443 ESTABLISHED'; do
    print -r -- "$clean"$'\n'"$line" > "$work/connections"
    refuse 'Direct traffic fails the check' check
    refuse 'Direct traffic prevents loading rules' on
    expect 'Refusal leaves no changes' "$gone"
done
print -r -- "$clean" > "$work/connections"

"$tool" on >/dev/null
expect 'Status is active after loading' '"$tool" status >/dev/null'
expect 'Status reports a numeric block count' '"$tool" status | grep -Eq "^Blocked packets: [0-9]+$"'
"$tool" on >/dev/null; "$tool" ensure
expect 'Repeated loads acquire only one token' '[[ $(grep -c "^-E" "$work/calls") == 1 ]]'
rm "$work/loaded"; "$tool" ensure
expect 'Restore rules after an external flush' '"$tool" status >/dev/null'
expect 'Clear old states only for the Claude address ranges' '[[ $(grep "^-k" "$work/calls" | sort -u | wc -l) -eq 2 ]]'
refuse 'Refuse test mode while the regular rules are active' test 192.0.2.10
expect 'Preserve regular rules after refusing test mode' 'grep -q "160.79.104.0/23" "$work/loaded" && "$tool" status >/dev/null'
for command in ensure on; do
    # Another program disabled PF with pfctl -d and left the token file behind.
    rm "$work/enabled"; : > "$work/calls"; "$tool" "$command" >/dev/null
    expect "A single $command recovers from external PF shutdown" '"$tool" status >/dev/null && [[ $(grep -c "^-E" "$work/calls") == 1 ]] && grep -qx -- "-X 12345" "$work/calls"'
done
"$tool" off >/dev/null; "$tool" off >/dev/null
expect 'Removal is complete and idempotent' "$gone"
refuse 'Status reports inactive after removal' status

touch "$work/fail-enable"; refuse 'Report errors when PF cannot start' on; rm "$work/fail-enable"
expect 'Clean up after PF activation fails' "$gone"
touch "$work/fail-load"; refuse 'Report rule loading errors' on; rm "$work/fail-load"
expect 'Clean up after loading fails' "$gone"

touch "$work/fail-states"
expect 'Keep rules and warn when stale states cannot be removed' '[[ "$("$tool" on 2>&1)" == *"could not clear"* ]] && "$tool" status >/dev/null'
rm "$work/fail-states"; "$tool" off >/dev/null

refuse 'Reject address ranges in test mode' test 0.0.0.0/0
refuse 'Prevent rule injection through test addresses' test '1.1.1.1 } pass all'
refuse 'Test mode requires an address' test
"$tool" test 192.0.2.10 2001:db8::10 >/dev/null
expect 'Test rules exclude Claude ranges' 'grep -q "192.0.2.10" "$work/loaded" && ! grep -q "160.79" "$work/loaded"'
"$tool" off >/dev/null

directory="$work/Library/Application Support/ClaudeGuardFirewall"
daemon="$work/Library/LaunchDaemons/local.claude-guard.firewall.plist"
"$tool" install >/dev/null
expect 'Install all files' '[[ -x "$directory/claude-guard-firewall" && -e "$work/service" ]] && /usr/bin/plutil -lint -s "$daemon" && "$tool" status >/dev/null'
refuse 'Reject a second installation' install
refuse 'Reject test mode after installation' test 192.0.2.10
"$tool" uninstall >/dev/null
expect 'Uninstall all files' "$gone"' && [[ ! -e "$directory" && ! -e "$daemon" && ! -e "$work/service" ]]'
touch "$work/fail-bootstrap"; refuse 'Report service startup failures' install
expect 'Roll back a failed installation' "$gone"' && [[ ! -e "$directory" && ! -e "$daemon" ]]'
expect 'Never flush global state' '[[ ! -e "$work/unexpected" ]]'
print -r -- "PASS offline firewall ($count cases)"
