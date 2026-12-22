# Claude-Clash

Configure Clash Verge Rev for [Claude-Guard 2.1.0-rc.1](../Claude-Guard.md). Each prompt works on its own. Use the node names and ports from the target Mac.

**[Full migration](prompts/full.md)** · **[Cleanup only](prompts/cleanup.md)** · **[Clash and Guard only](prompts/clash.md)**

## Choose nodes and apply the extension

1. Check the active subscription on the target Mac. Confirm the exact names of the standalone VLESS nodes you trust. Use one node if only one qualifies. A preferred node and its backup must share the same prefix and number. The installer accepts pairs such as `Example-01-primary` and `Example-01-backup` as well as the original Chinese role suffixes. Preserve the names exactly as the provider supplies them.
2. From the project root, make local copies. These commands preserve existing files.

   ```sh
   cp -n Claude-Clash/clash-verge.js Claude-Clash/clash-verge.local.js
   cp -n settings.example.json settings.json
   ```

3. Put the exact names in `CLAUDE_NODE_NAMES` at the top of `clash-verge.local.js` and in `pinnedProxy.allowedNodes` in the root `settings.json`. By default, only unique VLESS nodes in `config.proxies` without an upstream proxy qualify. For other protocols, update both `CLAUDE_NODE_TYPES` and `pinnedProxy.allowedNodeTypes`. Provider-only nodes require separate integration. The script excludes missing, ambiguous or incompatible entries. If none qualify, only `REJECT` remains.
4. Save the local copy as a persistent Clash Verge extension. Check script order and prefer the last extension of the target subscription. Preserve existing logic, merge constants and helpers and keep one `main` function. Have it return `applyClaudeProtection(config)` after all other changes. The extension replaces groups and listeners with matching names. Back them up and confirm they belong to this project first.
5. In Clash Verge, enable the system proxy, Rule mode, TUN, auto-route and strict routing. Configure TUN options in the app. Check the final rules, listener and DNS. If a port conflicts, disable the proposed configuration, identify the owner and update the port everywhere. Keep Claude closed until extension errors are resolved.
6. Merge the [example fields](claude-code.settings.example.json) into the current user's Claude Code settings. Keep existing plugins and model choices. Regular terminals should keep their mixed port. If zsh resets the proxy, preserve the dedicated port only in subprocesses marked `CLAUDE_CODE_PINNED_PROXY=1`.
7. The selector starts with `REJECT`. Choose a trusted node manually on first load, after losing a selection or when a node disappears. Save your work and run [Guard preflight](../Claude-Guard.md#manual-installation) from the project root. The node, rules, TUN and port ownership must all pass without warnings. Setup may proceed while waiting for the first listener connection. Selecting `REJECT` stops preflight.

## Keep settings in sync

| Setting | Clash | Guard or Claude Code |
| --- | --- | --- |
| Selector | `CLAUDE_PROXY_OR_BLOCK` | Guard `pinnedProxy.group` |
| Exact node names | `CLAUDE_NODE_NAMES` | Guard `pinnedProxy.allowedNodes`. Exclude `REJECT`. |
| Dedicated port | `CLAUDE_PORT` defaults to `17897` | Guard `pinnedProxy.port`, Code proxy variables and both sandbox proxy ports |
| Node types | `CLAUDE_NODE_TYPES` defaults to `["vless"]` | Guard `pinnedProxy.allowedNodeTypes` defaults to `["Vless"]`. Note the capital V. |
| Protected domains | `CLAUDE_DOMAINS` | Guard `protectedDomains` uses the same defaults if omitted |

Use `127.0.0.1` for the proxy host. On macOS, `localhost` may resolve to IPv6 `::1` first. The listener and Guard's ownership check use IPv4 only.

## AdsPower

**Set the proxy and verify the exit for each Claude profile.** The [installer](../README.md#adspower) can configure one profile through the local API. If it cannot do so, complete all four steps manually. Steps 3 and 4 are always required.

Limit this change to the intended profile. Other sites that the profile sends through the proxy will use the same node. The running Guard daemon leaves AdsPower settings alone.

1. Confirm the profile ID and record its existing proxy. Edit the profile's proxy and select **Custom**.
2. Select `SOCKS5`. Enter `127.0.0.1` and `17897`, or your local `CLAUDE_PORT`. Leave the credentials blank for the default configuration.
3. Click **Check Proxy**. Compare the returned IP and region with the expected node. Save only after they match, then check the start page the next time you open that profile.
4. In Clash **Connections**, check that the request entered the dedicated port and went through `CLAUDE_PROXY_OR_BLOCK` to the selected node. A `verified-by-connection` result from `./Status.command` confirms that Guard observed the listener binding. That result alone cannot identify the originating profile.

With **No Proxy**, the profile has no explicit proxy. If TUN handles only IPv4, public IPv6 traffic may leave through a physical interface. IPv6 rejection rules in Clash apply only to connections that reach the core. A test page shows the exit for one query. Check other requests, WebRTC and UDP separately.

To undo the change, restore that profile's recorded proxy. Leave other profiles and system-wide IPv6 alone.

## Rule order

The [extension](clash-verge.js) places ten domain rules first for traffic from the system proxy and TUN. The dedicated listener binds directly to the group and skips the rule table. The full template also configures the group, listener, UDP rejection rules, process rules and DNS.

```yaml
rules:
  - DOMAIN-SUFFIX,claude.ai,CLAUDE_PROXY_OR_BLOCK
  - DOMAIN-SUFFIX,claude.com,CLAUDE_PROXY_OR_BLOCK
  - DOMAIN-SUFFIX,anthropic.com,CLAUDE_PROXY_OR_BLOCK
  - DOMAIN-SUFFIX,anthropic.ai,CLAUDE_PROXY_OR_BLOCK
  - DOMAIN-SUFFIX,claudeusercontent.com,CLAUDE_PROXY_OR_BLOCK
  - DOMAIN-SUFFIX,claudemcpcontent.com,CLAUDE_PROXY_OR_BLOCK
  - DOMAIN-SUFFIX,claudemcpclient.com,CLAUDE_PROXY_OR_BLOCK
  - DOMAIN-SUFFIX,claude.app,CLAUDE_PROXY_OR_BLOCK
  - DOMAIN-SUFFIX,claude.dev,CLAUDE_PROXY_OR_BLOCK
  - DOMAIN-SUFFIX,clau.de,CLAUDE_PROXY_OR_BLOCK
```

- **UDP.** The group sets `disable-udp: true`. If the selected route lacks UDP support, Mihomo may continue matching. Ten subsequent rejection rules cover the same suffixes before the process and path rules and the original subscription rules. See [Mihomo rule order](https://wiki.metacubex.one/en/config/rules/) and [group options](https://wiki.metacubex.one/en/config/proxy-groups/).
- **Processes.** Rules cover Desktop, its helpers, bundled Claude Code and terminal installs under `~/.local` and Homebrew. The npm version runs as `node` and relies on domain rules so unrelated Node programs remain unaffected.
- **Local services.** Claude processes can reach local networks directly for services such as MCP. Other processes keep their own rules. Because the dedicated listener skips the rule table, Code must list local services in both `NO_PROXY` and `no_proxy` when using it.
- **Listener.** `claude-pinned-local` listens only on `127.0.0.1`, disables UDP and sets `proxy: CLAUDE_PROXY_OR_BLOCK`. The group binding applies even in Direct or Global mode or if rules disappear. The system proxy and TUN rely on domain and process rules **in Rule mode only**. Keep Rule mode enabled. See [Mihomo listeners](https://wiki.metacubex.one/en/config/inbound/listeners/).
- **DNS.** The script enables fake IP and supplies `proxy-server-nameserver` for node hostnames when missing. All ten suffixes use `https://1.1.1.1/dns-query#CLAUDE_PROXY_OR_BLOCK`. Check more specific DNS rules, hosts entries, browser resolvers and later extensions. Unrelated site settings are preserved. See [Mihomo DNS](https://wiki.metacubex.one/en/config/dns/) and [Clash Verge extension order](https://www.clashverge.dev/guide/extend.html).
- **Command sandbox.** Both HTTP and SOCKS ports point to the dedicated listener. The custom proxy handles the corresponding filtering. Check external apps, individual tools and local MCP services separately. See [Claude Code sandbox scope](https://code.claude.com/docs/en/sandbox-reference) and [settings](https://code.claude.com/docs/en/settings-reference).

## Verification and rollback

From the project root, use Node.js 18 or later to run the offline tests. Synthetic profiles cover node selection, UDP rejection order, process paths, LAN exceptions, DNS, port collisions, repeated loads and missing nodes.

```sh
node --test Claude-Clash/test/rules.test.cjs
```

Use the target version of Mihomo with `-t` on a temporary configuration. Run `python3 Tests/Integration/mihomo.py /path/to/mihomo` with Node.js 18 or later to check loopback routes across modes, node removal, listener overrides and UDP failures. Preflight reads the controller without generating application traffic. Check domain rules, both port owners, the selected group, DNS and sandbox settings. Run fault tests only in an isolated environment without public network access. Static checks and loopback tests cannot establish how every external application will behave.

Before rolling back, save your work and prevent Claude requests during the transition. Restore the extension, Code settings and any shell sections you edited from your backups. Check that the restored listener, group and Guard settings agree before resuming. For cleanup alone, use the inventory to restore each recoverable setting.
