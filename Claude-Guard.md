# Claude-Guard

[Claude-Protect](README.md) · [Clash routing guide](Claude-Clash/README.md) · [Full setup prompt](Claude-Clash/prompts/full.md)

Claude-Guard **2.1.0-rc.1** monitors Claude connections on macOS with Clash Verge Rev and Mihomo.

1. In Rule mode, the **Clash template** directs public Claude traffic to a dedicated group. The selector starts with `REJECT`. If a selection disappears, choose a node manually.
2. **Guard** keeps checking the listener, nodes and rules. The default `enforce` mode requests an immediate quit for direct traffic risks or persistent verification failures. Other problems start a countdown. For notifications only, choose `alert-only`.

| Path | Typical users | How it works |
| --- | --- | --- |
| Dedicated listener at `127.0.0.1:17897` | Claude Code configured with the example and [selected AdsPower profiles](Claude-Clash/README.md#adspower) | Clash binds this listener directly to the group. Connections sent here keep that binding in Direct and Global modes and when routing rules disappear. |
| TUN and ordinary proxy ports | Claude Desktop and browsers without an explicit dedicated proxy | These paths depend on Rule mode and routing rules. Guard can react after detection and cannot preempt traffic. |

## Coverage

| Target | Action in enforce mode |
| --- | --- |
| Claude Desktop | Force quit, then optionally reopen once after recovery |
| Claude Code processes | Independent termination is off in the supplied template. With CLI targeting enabled, send `SIGTERM`, then `SIGKILL` if still running after the default three seconds. Desktop termination can interrupt embedded Code. |
| Claude sites in browsers | **Notify only.** Leave browsers open. |

### Limits

- **There is a detection interval.** Guard polls once per second and checks listener ownership every second by default. A core exit or a route or interface change can prompt an earlier check. Traffic may leave the dedicated path during verification, retries or a countdown.
- **Guard cannot filter packets at the system level.** Switching to Direct or Global mode, turning off TUN, quitting Clash or removing rules can let system proxy and TUN traffic bypass the group before Guard reacts. Alert-only mode keeps processes running.
- **Binding checks are passive.** Guard observes connections that clients open. It generates no probes for this check. If the same core process changes only the listener binding and the controller exposes no change, detection has to wait for the next connection. That connection may already have taken an unintended route. A short connection opened and closed between polls can go unseen.
- **Browsers receive alerts only.** Default detection covers AdsPower Global, SunBrowser and helpers within their app bundles. Assigning a connection to a browser requires both a process path and a protected domain from Mihomo. An IP test page alone does not trigger a Claude domain warning. Connections through the dedicated listener can still supply binding evidence.
- Interrupted requests may need to be restarted manually.

## Requirements

Use macOS 12 or later on Apple silicon, or macOS 14 or later on Intel. Install the Xcode Command Line Tools. Guard builds and signs the program locally. Enable Rule mode, TUN and auto-route in Clash Verge Rev.

For normal setup, double-click [Install.command](Install.command) and follow the [installation guide](README.md#install-or-upgrade). AdsPower users must also [configure and verify each profile](README.md#adspower). The next steps cover manual setup.

## Configure Clash

Follow the [routing guide](Claude-Clash/README.md) to install [clash-verge.js](Claude-Clash/clash-verge.js). The extension adds the `CLAUDE_PROXY_OR_BLOCK` group, dedicated listener, routing rules and DNS settings while preserving existing subscription rules.

After it loads, choose a node in `CLAUDE_PROXY_OR_BLOCK` on the Clash Verge **Proxies** page. The dedicated group sits alongside the existing groups, so other applications keep their usual routes.

## Manual installation

```sh
cp -n settings.example.json settings.json
```

Set `pinnedProxy.allowedNodes` to the exact names used by the extension. Delete unused placeholders. Run a preflight build and check. This leaves applications running and installs nothing.

```sh
./Install.command --check
```

Preflight can proceed while **waiting for a connection**. In that state the node, rules, TUN and port ownership passed, but Guard has yet to observe a connection that verifies the listener binding.

Save your work after preflight passes, then run the installer and check the service.

```sh
./Install.command --guard-only
./Status.command
```

The default `action.mode=enforce` allows Guard to quit Claude. For notifications only, set `action.mode` to `alert-only` in the installed `settings.json`. A mode change resets any countdown. Switching back to alert-only cancels any pending `SIGKILL`.

Guard installs in `~/Library/Application Support/ClaudeProxyGuard/`. The login item is `~/Library/LaunchAgents/local.claude-proxy-guard.plist`. These paths remain unchanged for compatibility.

## Upgrade

### Automatic upgrade from v1.2.0 or an earlier preview

Save your work and close Claude Desktop, Claude Code and Claude tabs. Extract the new package, double-click `Install.command`, choose trusted nodes and confirm. Before reloading, the installer backs up the extension, runtime configuration, Guard settings, executable and legacy source file where present. If the upgrade fails, it tries to restore the previous files and selection. A reload may briefly interrupt connectivity.

Automatic setup recognizes the original v1.2.0 and earlier Chinese and English preview templates with local node names and port changes. It can preserve a custom `main` that follows the standard protection functions and returns `applyClaudeProtection(config)`. If the protection functions were edited, a port conflicts or script ownership is unclear, setup stops and preserves the original file.

### Manual Guard upgrade

The `--upgrade` path updates Guard only. Back up the old extension, merge any custom logic into the new Clash template, enter the local nodes and port, reload and select a node manually. The new script must bind the listener to the group with `listeners[].proxy`. Legacy `IN-NAME` routing alone fails preflight.

```sh
./Install.command --upgrade --check
./Install.command --upgrade
```

The installer verifies ownership and checks the new version before replacing the executable and restarting the service. It keeps logs and settings, fills in defaults for new fields and saves the previous settings in `settings.json.bak`. A failed upgrade triggers rollback.

- `--upgrade --check` checks whether the upgrade can proceed without applying it.
- `--upgrade --reset-settings` uses `settings.json` from the project directory.

By default, upgrades read `~/Library/Application Support/ClaudeProxyGuard/settings.json`. They keep the v1.2.0 `nodeType`. A missing action mode defaults to `enforce`, retaining the automatic quit behavior from v1.2.0. Preflight highlights an explicit `alert-only` setting and keeps it.

## What happens when checks fail

| Condition | Default enforce behavior |
| --- | --- |
| Clash exits, the core stops, Direct or Global mode is active, TUN is off, the listener or rules lead to `DIRECT`, or UDP skips a disabled group and falls back to a direct route | Notify and request an immediate quit. |
| A readable listener table confirms a missing port or wrong owner | Request an immediate quit after confirmation. Unreadable tables enter verification retries. |
| The listener uses another proxy, group membership differs or rules route to another proxy | Notify and start a ten-second countdown. Keep checking and cancel on recovery. |
| Verification cannot finish, or a rule cannot be evaluated | Recheck for at least 30 seconds and three polls. Quit immediately if the result is still unknown. |
| The controller remains unresponsive | Wait up to 45 seconds, then quit immediately. |
| No connection has used the listener | Wait for a connection. Keep processes running and leave the binding unverified. |
| The selected node is offline or the group selects `REJECT` | Keep processes running. Report `protected-offline` if binding was verified previously. Otherwise wait for a connection. |

After a countdown expires, reopening Claude before checks recover triggers an immediate quit without another countdown.

### Long sessions and recovery

The daemon reads `/rules` and `/connections` concurrently. Each batch belongs to a specific core and control socket. A pending request never counts as a completed failure. The daemon checks the mode, listener owner and selected node while waiting. An unreadable controller or a persistent unknown result can still trigger a quit. The one-shot status command uses shorter synchronous reads.

During a table delay, offline waiting requires previous validation on the same core and tunnel, strict routing, Rule mode, the expected listener owner and selection, and no other addressed uplink. An unknown uplink cannot authorize an indefinite wait. Guard does not install a packet filter or force an application into offline mode.

With `reopenAfterProtection` enabled, an accepted termination request for a single Desktop instance creates one in-memory ticket. The app must exit. Reopening requires at least three completed checks over five seconds, an active uplink, verified TUN routes, strict routing, a matching system proxy, a live approved selection and a matching app executable. A manual launch cancels the ticket. Restarts discard tickets and the minimum interval between launch attempts is 60 seconds.

The app can reopen while the dedicated listener is awaiting a connection if no binding incident is outstanding. After a binding failure Guard requires fresh evidence of the correct binding. Reopening never verifies a public exit IP, replays a prompt or guarantees task resumption.

### Alert-only mode

With `action.mode` set to `alert-only`, Guard leaves every program running and repeats the notification every `reminderSeconds` seconds while a problem persists.

Guard uses the system `osascript` tool. Notifications may appear under **Script Editor** in **System Settings → Notifications**. Check those permissions if notifications are missing.

### How Guard verifies routing

Guard first checks that the current core owns the dedicated port exclusively. It then inspects connections through the dedicated listener in `/connections`. The core must report a direct listener binding to the dedicated group and the currently selected exit node. Reaching that node through ordinary rules, subrules or Global mode is insufficient. A direct exit triggers immediate action. A different node, including the backup, counts as a fault.

An observed reload, mode change or node switch invalidates prior evidence. Guard needs a new connection to verify the binding. See the [Mihomo routing implementation](https://github.com/MetaCubeX/mihomo/blob/v1.19.33/tunnel/tunnel.go#L299-L307).

Guard evaluates HTTPS, UDP and process rules in order. It distinguishes exact domains, more specific suffixes and other subdomains. Covering only the root and `api.` fails. Keywords, wildcards and regular expressions that cannot be ruled out trigger a recheck. If a group or node cannot carry UDP, Guard follows later rules to check that they reject the traffic. A confirmed direct path takes priority over ordinary issues such as a missing port.

A snapshot simulates common browser paths and processes seen so far. The daemon also checks actual connection chains. `browsersOutsidePin` lists browsers whose dedicated route could not be confirmed. A browser alert alone never causes Guard to quit other Claude work.

The controller does not expose the full contents of `RULE-SET`, `GEOSITE` or public `IP-CIDR` rules. If one precedes the Claude rules and sends traffic anywhere other than the group or `REJECT`, Guard reports an unknown result. Keep the Claude rules first, as in the template.

## Configuration reference

Guard reloads the installed `settings.json` within about one second of an edit. You can also send `SIGHUP`. If the file is invalid, Guard sends a notification and keeps the previous settings. `pinnedProxy` is required. A missing, misspelled or null value is rejected.

| Field | Default | Meaning |
| --- | --- | --- |
| `policy` | `tun` | Require TUN. Other choices are `system` and `either`. |
| `reopenAfterProtection` | Template `true`, omitted `false` | Reopen Desktop only in enforce mode with TUN policy and a pinned proxy. |
| `socketPath` | `auto` | Discover the Mihomo control socket or supply its absolute path. |
| `protectedDomains` | See below | Each domain includes all its subdomains. A custom list replaces all defaults. |
| `pinnedProxy.port` | Required | The dedicated port must listen only on `127.0.0.1`. |
| `pinnedProxy.group` | Required | Name of the dedicated group. |
| `pinnedProxy.allowedNodes` | Required | Allowed node names. |
| `pinnedProxy.allowedNodeTypes` | `["Vless"]` | Other supported types include `Trojan`, `Hysteria2`, `Vmess`, `Shadowsocks` and `Tuic`. |
| `pinnedProxy.allowedGroupTypes` | `["Selector"]` | Also accepts `URLTest` and `Fallback`. Manual selectors must start with `REJECT`. |
| `pinnedProxy.allowDialerProxy` | `false` | Allow an upstream `dialer-proxy`. |
| `action.mode` | `enforce` | Choose `enforce` or `alert-only`. |
| `action.countdownSeconds` | `10` | Delay for nonurgent failures, 0–120 seconds. |
| `action.notifications` | `true` | Send system notifications. |
| `action.reminderSeconds` | `60` | Repeat interval for alert-only and browser notifications. |
| `action.cliKillGraceSeconds` | `3` | Delay between `SIGTERM` and `SIGKILL` for Claude Code. |
| `targets.desktop.enabled` | `true` | Monitor Claude Desktop. |
| `targets.cli.enabled` | Template `false` | Target Code processes independently. Legacy settings without targets retain CLI monitoring unless Desktop recovery was enabled. |
| `targets.cli.pathPatterns` | Built in | Executable paths. Each must contain `claude`. A wildcard `*` can span directories. |
| `targets.cli.nodeScriptMarkers` | Built in | Match Node or Bun entry script suffixes and ignore preloads and inline code. |
| `targets.browsers.enabled` | `true` | Enable browser alerts. |
| `targets.browsers.pathPatterns` | Built in | Custom lists replace the defaults. Add `*/SunBrowser.app/*` and `*/AdsPower Global.app/*` to an existing list if needed. |
| `thresholds.recheckSeconds` / `recheckPolls` | `30` / `3` | Minimum recheck time and poll count for unknown results. |
| `thresholds.coreGraceSeconds` | `45` | Longest wait for an unresponsive controller before quitting. |
| `thresholds.listenerRecheckSeconds` | `1` | Port ownership recheck interval, 1–60 seconds. |
| `log.maxBytes` / `log.keepFiles` | `5242880` / `3` | Maximum log size and number of rotated logs to keep. |
| `connectivity.enabled` | `true` (example uses `false`) | Allow active requests to the public network to check node connectivity. |

The default domains are `claude.ai`, `claude.com`, `anthropic.com`, `anthropic.ai`, `claudeusercontent.com`, `claudemcpcontent.com`, `claudemcpclient.com`, `claude.app`, `claude.dev` and `clau.de`. The example omits the list to pick up future defaults on upgrade. When customizing the list, update `CLAUDE_DOMAINS` in the Clash script as well.

## Status and logs

Run `./Status.command` for a snapshot and recent log entries. `verificationDetail` identifies the failed check. For example, `rule#12:GeoSite host=claude.ai tcp` refers to rule index 12, counting from zero.

Read the listener and system paths separately alongside `decision`.

| Field | Information |
| --- | --- |
| `pinnedPortStatus` | Port ownership, `binding` and the last observation time |
| `systemPathStatus` | TUN, system proxy and routing checks. `monitored-only-no-preblock` indicates detection after the fact. |
| `browserStatus` | Browsers currently accessing Claude, with alerts only |
| `actionPolicy` | Action mode, countdown and Claude Code grace period |

| Binding | Meaning |
| --- | --- |
| `verified-by-connection` | The most recently observed connection had the expected binding. |
| `awaiting-connection` | Guard needs a connection to check the binding. |
| `mismatch` | The observed binding differs from the expected route. |
| `direct` | A direct connection was observed. |
| `unavailable` | Guard could not perform the check. |

The status command sees only current connections. When idle it commonly reports `awaiting-connection`. See the daemon log for earlier observations.

The installation directory contains `guard.log`. It uses local time and rotates at 5 MB by default. `stdout.log` and `stderr.log` capture unexpected output such as crashes.

## Uninstall

```sh
./Uninstall.command
```

This removes the background service and login item. The old executable, settings and logs move to a sibling directory named `ClaudeProxyGuard-disabled-YYYYMMDD-HHMMSS`. Delete it after confirming you no longer need it.

## Development

```sh
swift build -c release
swift test
node --test Claude-Clash/test/rules.test.cjs
zsh Tests/Integration/preflight.zsh
/usr/bin/python3 -I Tests/Integration/installer.py
zsh Tests/Integration/firewall.zsh
python3 Tests/Integration/mihomo.py /path/to/mihomo
/usr/bin/python3 -I Tests/Integration/installer_mihomo.py /path/to/mihomo
```

Use a Swift toolchain with Swift Testing, Node.js 18 or later, Python 3 and a local Mihomo binary. The Mihomo routing suite uses a temporary directory, a private control socket and three loopback endpoints for the preferred node, backup and direct destination. The test core runs with TUN and DNS disabled. The decision layer simulates an active TUN.

`.build/release/claude-proxy-guard --config settings.json --dry-run` monitors continuously and prints the actions Guard would take without executing them.
