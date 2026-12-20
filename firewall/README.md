# Experimental PF firewall

The optional firewall blocks **direct connections from physical network interfaces to two Anthropic address ranges**, `160.79.104.0/23` and `2607:6bc0::/48`. With a working proxy, the physical interface should carry traffic to the proxy node, so ordinary proxied use should be unaffected.

Manually loaded rules have been tested on one Mac. The [test record](#test-record) lists the limits. The startup service has not been tested on a live machine. [Install.command](../Install.command) leaves the firewall disabled unless you separately enable it.

## Expected coverage

- Direct connections to those ranges after Clash quits or the TUN interface disappears.
- Connections made by the core to those ranges in Direct mode.
- Direct IPv6 connections to those ranges that bypass the proxy.

## Outside the scope

- DNS queries.
- Third-party hosting, including `downloads.claude.ai`, `a-cdn.anthropic.com` and `s-cdn.anthropic.com`.
- Traffic through other VPN tunnels.
- An incorrect proxy node in Global mode.
- New Anthropic address ranges. The script uses fixed prefixes and has no automatic change alerts.

## Impact

Rules apply to every account and service on the Mac. A proxy node inside either range would also become unreachable. The script can detect such conflicts only in current connections.

## Commands

```bash
firewall/claude-guard-firewall check
```

`check` and `rules` run without administrator privileges and leave the active rules unchanged. `on`, `off`, `status`, `test`, `install` and `uninstall` require `sudo`.

## Rollback

```bash
sudo firewall/claude-guard-firewall off
```

`off` clears this tool's anchor and releases its own PF token. Loading rules clears existing connection states for the targeted ranges to prevent them from bypassing the new rules. It preserves unrelated states and leaves PF available to other applications.

Manually loaded rules also disappear after a restart. If you installed the startup service, run `uninstall` to prevent it from reloading the rules. To update an installed copy, run `uninstall` followed by `install`. Expect a short gap in coverage.

## P2-0 live test

```bash
sudo zsh Tests/Firewall/p2-0.zsh en1 TEST_IPV4 TEST_IPV6 TCP_PORT
```

Use a test host under your control with a TCP service such as SSH on that port. Substitute `-` for an unavailable address family. During this test the rules block only the test host. They are removed on exit, interruption or after five minutes.

Use the physical interface capture to judge the result. A pass requires outgoing packets before loading, zero during the test and restored traffic after removal. A baseline with no outgoing packets gives an unknown result.

Test Desktop, browsers, Tailscale coexistence, sleep and wake, `/etc/pf.conf` reloads and restarts separately. If P2-0 fails, stop at the first stage.

## Test record

**December 17, 2026 · macOS 15.8.3 · Wi-Fi (en1) · IPv4**
The target was port 22 on a private server.

- All checks passed on the second run. Python TCP, Python UDP, curl, curl as root and an existing connection sent zero IP packets while the rules were active. The idle control registered zero. All four kinds of new traffic resumed after removal. PF counted five blocked packets.
- The first run counted one extra line per check. The raw capture from the second run showed a blank line at the end of the tcpdump output. The first script counted lines, including that blank line.

The IPv6 run against port 443 of a public mirror also passed. It added a curl test using system routing without binding to an interface. PF counted six blocked packets. Before loading the rules, that curl request went directly through en1 despite Clash running with TUN enabled and `ipv6: false`. That Clash setting alone did not stop direct IPv6 connections on this Mac.

Only the IPv4 test was repeated. The other checks ran once each.

**December 17, 2026 · Actual Claude ranges with Clash running normally for five minutes**
Proxied access to `claude.ai` and `api.anthropic.com` worked before and after loading. Direct IPv6 to an unrelated site also worked. The blocked packet count was zero.

**December 17, 2026 · Fault tests on the actual Claude ranges**
All eight checks passed. Each recorded zero packets to the ranges on en1 and a positive PF block count. The tests covered direct IPv6 with Clash running, IPv4 through the system proxy in Direct mode, and unproxied IPv4 and IPv6 in Direct mode, with TUN disabled and after Clash quit. To repeat this manual test, quit Claude first, then run `sudo zsh Tests/Firewall/p2-1-fault.zsh en1`.

Two later changes have only been tested offline. They reacquire the PF token after another program disables PF and clear old states for the target ranges when loading.

The fault tests used curl once per scenario. They did not cover real Desktop or browser reconnects, existing proxied connections at the instant of a fault, DNS, network changes, sleep and wake, `/etc/pf.conf` reloads, restarts or installation and removal of the live service.
