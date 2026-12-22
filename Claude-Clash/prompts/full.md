# Full migration prompt

For a new Mac or a complete migration, copy the entire block to Codex on the target computer.

```text
Clean up obsolete local Claude data, migrate old proxy settings and configure dedicated Clash routing with Claude-Guard on the target Mac. Preserve long-running tasks and prevent Claude from connecting directly. Apply and verify the approved changes.

Use the bundled files for Claude-Protect with Claude-Guard 2.1.0-rc.1 first.
https://github.com/CC2001upupup/Claude-Protect/tree/feature/guard-2.1
If you need a local copy, retrieve the source from the project's feature/guard-2.1 branch and review it first.
Confirm that VERSION reads "Claude-Guard 2.1.0-rc.1". The older v1.2.0 release package cannot be used to run this procedure.
Never commit user data.

Start with Part 1. On a working machine, identify the cleanup steps you can skip and wait for me to confirm the scope. On a new computer without old data, go straight to Part 2.
While waiting for confirmation to remove data or switch networks, prepare rules and offline tests in a temporary directory. Explain the consequences of every irreversible step.

Part 1. Clean up the old environment

Review and clean up old Claude data and obsolete proxy settings on this computer before configuring Clash Verge Rev and Claude-Guard 2.1.0-rc.1.
Only handle items the current user has authorized and whose ownership you can verify. Make no assumptions about previous clients, their number, ports, paths or subscription names. Continue with applicable steps even if no VPN has ever been installed.

Keep steps 1–11 read-only. Prepare an inventory and plan. Begin cleanup only after the backups and confirmations in step 12.

A. Inspect the system and protect ongoing work

1. Identify the OS, logged-in user, shell, real home directory, browsers and profiles, active Clash subscription and installed Guard version. Identify the proxy to keep. If you cannot distinguish current clients from obsolete ones, show a redacted list and wait for my choice.

2. Check for active Claude Desktop and Code sessions, IDE tasks, remote jobs, SSH sessions, Python and MATLAB work. Do not launch or sign in to Claude or send real Claude requests as tests. If long jobs are running, continue the read-only inventory, defer anything that could interrupt them and explain the impact.

3. Present a local inventory with the location, ownership evidence, proposed action, potential data loss and recovery method for each item. Report only the names or presence of credentials. Keep logs, chat contents, cookie values, keys, full subscription URLs, proxy server addresses and personal identifiers out of reports and Git commits.

B. Identify the previous network setup

4. Trace installed applications, system VPN configurations, network extensions, proxy settings, login items and background services to their owners. Check app IDs, signatures or publishers, binary paths, service definitions and listening processes. Consider multiple clients, native VPNs, browser extensions, PAC files, custom scripts and terminal proxies. A similar name or shared port alone cannot establish ownership.

5. For each network service, record HTTP, HTTPS, SOCKS, PAC, auto-discovery, bypass lists, DNS, static routes and active virtual interfaces. Inspect browser proxy extensions, the shell startup files actually in use (including .zshenv, .zshrc, .bashrc or PowerShell profiles), session and user variables, Git, package managers and IDE proxy settings. Check upper- and lowercase HTTP_PROXY, HTTPS_PROXY, ALL_PROXY and NO_PROXY. Look for startup or shell scripts that reinstate an old proxy.

6. Identify campus authentication, institutional VPNs, managed settings, certificates, research server routes, SSH tunnels, virtual machines and services other programs need. An interface name such as utun, a common port or an HTTP proxy variable is insufficient evidence for removal. Avoid bulk resets of networking, DNS, routes, certificates or firewall rules.

7. For each confirmed obsolete client, record the original values and uninstall method. Prefer the client or system controls to disable or uninstall it. Identify only its own stale launch items, orphaned files and redundant proxy settings. Record “none found” and move on when there are no leftovers. Preserve working connectivity and prevent Claude requests during the transition.

C. Inventory Claude data by installation method

8. Check each browser profile previously used. Cover claude.ai, claude.com, anthropic.com, anthropic.ai, claudeusercontent.com, claudemcpcontent.com, claudemcpclient.com, claude.app, claude.dev, clau.de and their subdomains. Inventory cookies, caches, Local Storage, IndexedDB, service workers, site permissions and related extension grants. Prefer per-site browser controls. Preserve unrelated sign-ins, bookmarks and profiles. Flag any changes that may sync to other devices.

9. For Claude Desktop, verify the actual application ID and installation channel before identifying the app, dedicated containers, Application Support data, caches, preferences, logs, updater, embedded browser data and system credentials. On macOS check the real installation location, ~/Library/Application Support/Claude, user and system Applications folders and Keychain entries clearly associated with the old login. On Windows check the corresponding %APPDATA% directory, installation package and Credential Manager. Explain the different effects of signing out, resetting local data and uninstalling.

10. For Claude Code, inspect native installs, package managers, IDE extensions, the component bundled with Desktop and every executable path. Check CLAUDE_CONFIG_DIR, .claude and .claude.json in the home directory, system credential storage, older grants, environment variables, history, plugins, MCP, hooks, settings backups and caches. Manage bundled components through their host. Remove a standalone CLI only through the method matching its installation. Never print token values.

11. Determine which CLAUDE.md files, project .claude directories, sources, uncommitted changes, research data, team settings, custom skills and MCP configurations belong to ongoing work. Preserve Claude-Guard, the active Clash subscription, dedicated listener and safety rules. Never recursively delete folders based on keywords such as claude, proxy or vpn. Limit this task to local data. Ask separately before revoking cloud access, deleting accounts or changing another device.

D. Back up, execute and verify

12. Show me one itemized plan. Back up recoverable settings in a private local directory outside the repository and synced folders. Restrict access to the current user. Record original paths, permissions and checksums. Minimize copies of reusable credentials. Explain the consequences and wait for my explicit confirmation before uninstalling, removing logins, deleting history or credentials, or taking any irreversible action. Continue other read-only work while waiting.

13. After confirmation, handle one approved item at a time. Stop obsolete clients from restoring old settings before removing their leftovers. Keep and flag anything whose ownership remains uncertain. Explain the precise target and purpose of any administrator access. Leave unrelated programs alone. Do not empty the trash or delete backups automatically.

14. Use local checks to verify obsolete services, stale ports, duplicate proxies, credential status and site data. Check proxy sources in a new shell and confirm that campus networking and the current Clash setup still have the settings they need. Do not contact Claude, switch real Wi-Fi, disable TUN or terminate running jobs just to test. Mark anything requiring a restart as pending verification.

15. Summarize what was cleaned, preserved or left for confirmation. Include verification results, backup locations and per-item rollback instructions. Stop here for a cleanup-only request. For a combined setup, proceed to Clash configuration after cleanup is complete or I have confirmed it can be skipped.

Part 2. Configure Clash and Claude-Guard

Configure and verify dedicated Claude routing on this computer using the installed versions of Clash Verge Rev, Mihomo, Claude Desktop and local Claude Code. Integrate the result with Claude-Guard 2.1.0-rc.1.
Send public Claude requests through the designated local proxy node. If it is unavailable, requests must fail without falling back to a direct route.
During a campus outage or Wi-Fi change, keep processes running while local safety conditions remain verifiable. Preserve other applications' normal workflows.

Project files and supported systems

- Locate Claude-Clash/clash-verge.js, Claude-Clash/claude-code.settings.example.json and the root settings.example.json. The template entry point is applyClaudeProtection(config). Use the requirements below for offline setup as well.
- Guard 2.1.0-rc.1 uses macOS AppKit, TUN and a LaunchAgent. Confirm the OS and actual core version. On other platforms, apply only the parts you can verify and identify missing Guard capabilities. Do not reuse macOS paths, process names or login items on Windows.

A. Prepare

1. Start with a read-only inventory of the active subscription, original configuration, global and profile script order, merged runtime configuration, system proxy, mixed port, TUN, DNS, shell environment and installed Guard. Inspect only the metadata you need. Redact node addresses, subscription links, accounts, tokens and keys in logs and reports.

2. Check for active Claude, SSH, MATLAB, Python and other long-running tasks. Avoid interrupting work. If a step would reload the network or let Guard quit a busy Claude process, prepare and validate the candidate in an isolated directory and wait for a safe window to apply it. Never disable protection as a test.

3. Create a private local backup outside the repository, readable only by the current user. Save the original configuration files, extensions, relevant shell sections, Guard settings and login items that will change. Record their permissions, checksums and rollback steps. Preserve custom routing and working connectivity.

B. Identify the dedicated exit on this Mac

4. Compare the active subscription with the actual proxy list. Use the nodes I explicitly choose. For names like Example-01-primary and Example-01-backup, match the same prefix and numeric ID with ^(.+)-([0-9]+)-(primary|backup)$. Also recognize the provider's original Chinese suffixes for primary and backup. Keep the exact names and pair only matching naming conventions. Cross-check the current subscription and allowlist. Never copy IDs, provider names, usernames or node names from another computer.

5. By default, accept only confirmed standalone VLESS nodes with exact name matches. Get my approval before using another protocol, then update CLAUDE_NODE_TYPES and Guard's pinnedProxy.allowedNodeTypes together.
Exclude nested groups, proxy chains, dialer-proxy, DIRECT, PASS and unknown exits. If several candidates remain ambiguous, names conflict, only a provider is available without individual nodes, or the protocol is unclear or incompatible, start with a REJECT-only candidate. Explain the reason and wait for my selection. Keep Claude closed until there is a trusted node. A REJECT-only state is unusable. Never adopt unfamiliar nodes automatically after a refresh.

6. Create the manual selector CLAUDE_PROXY_OR_BLOCK with disable-udp: true. Put REJECT first and include only approved nodes that still exist. If every allowed node disappears, leave only REJECT. On first load, a removed node or loss of a saved selection, stay on REJECT until the user selects a node. Preserve an explicit REJECT choice. Do not switch automatically to another exit if the preferred node fails. Verify that the selected node is on the allowlist.

7. Keep the ordinary system proxy on the actual mixed-port. Prefer an available 127.0.0.1:17897 for the dedicated mixed listener. Name it claude-pinned-local, set proxy: CLAUDE_PROXY_OR_BLOCK and udp: false and omit rule. Check for port conflicts. If you change the port, update Clash, Claude Code and Guard together. Keep the listener off the LAN.

C. Persist the Clash rules

8. Use a persistent Clash Verge Rev extension at the last stage that can affect final rule order. Preserve the original main function's useful logic, pass its output to applyClaudeProtection and return the result. Avoid duplicate main functions, listeners and groups. Changes to runtime YAML alone will disappear on reload.
Put eligible node names in CLAUDE_NODE_NAMES in a local clash-verge.local.js outside the repository or ignored by Git. An empty array permits only REJECT. Verify ownership of conflicting names before merging.

9. Use Rule mode, TUN, auto-route, strict routing and find-process-mode: always. Check system DNS, Mihomo DNS interception and domain identification. Inspect excluded routes, proxy exceptions, PAC, browser secure DNS, WebRTC, QUIC and IPv6 for routes outside the intended path. Explain any system-wide changes to IPv6, UDP, STUN or the firewall before applying them. Prefer restrictions specific to Claude.

10. The ten rules below must come first. They cover Desktop and browser connections through the system proxy or TUN in Rule mode. The dedicated listener is bound to its group and skips the rule table. Remove obsolete IN-NAME,claude-pinned-local rules. Guard verifies the binding passively on client connections. Every protected domain and its subdomains must match the dedicated group first. Earlier opaque rules can make verification impossible.

DOMAIN-SUFFIX,claude.ai,CLAUDE_PROXY_OR_BLOCK
DOMAIN-SUFFIX,claude.com,CLAUDE_PROXY_OR_BLOCK
DOMAIN-SUFFIX,anthropic.com,CLAUDE_PROXY_OR_BLOCK
DOMAIN-SUFFIX,anthropic.ai,CLAUDE_PROXY_OR_BLOCK
DOMAIN-SUFFIX,claudeusercontent.com,CLAUDE_PROXY_OR_BLOCK
DOMAIN-SUFFIX,claudemcpcontent.com,CLAUDE_PROXY_OR_BLOCK
DOMAIN-SUFFIX,claudemcpclient.com,CLAUDE_PROXY_OR_BLOCK
DOMAIN-SUFFIX,claude.app,CLAUDE_PROXY_OR_BLOCK
DOMAIN-SUFFIX,claude.dev,CLAUDE_PROXY_OR_BLOCK
DOMAIN-SUFFIX,clau.de,CLAUDE_PROXY_OR_BLOCK

11. Immediately follow the domain rules with AND,((NETWORK,udp),(DOMAIN-SUFFIX,DOMAIN)),REJECT for each of the ten suffixes. These rules block UDP that falls through when the group disables it.
Next, route the actual Desktop, Helper, Renderer, GPU and Plugin processes and installed app paths. Reject UDP for each process or path first, then route remaining traffic through the dedicated group. Cover the system and user Applications folders, bundled Code and terminal Claude Code installations under ~/.local and Homebrew. The npm version runs under node and relies on the domain rules.
Place local network exceptions for Claude processes before the process rules so services such as local MCP remain reachable. Put this block before the subscription's general DIRECT, GEOIP, PROXY and MATCH rules. Never route all curl, Python, Node, Chrome or MATLAB processes to the dedicated group.

12. Set enhanced-mode to fake-ip. Ensure proxy-server-nameserver can resolve nodes independently of the dedicated group. For all ten domains and their subdomains, map +.DOMAIN to https://1.1.1.1/dns-query#CLAUDE_PROXY_OR_BLOCK in nameserver-policy.
Preserve unrelated DNS rules. Look for conflicts from exact subdomains, combined keys, hosts entries, later overrides and other resolvers. Confirm the current Mihomo core owns the dedicated listener. Check the complete effective configuration as well as the script.

D. Configure the system, terminals and Claude Code

13. Enable the system proxy on the local mixed port. Check HTTP_PROXY, HTTPS_PROXY, ALL_PROXY and NO_PROXY and their lowercase forms in ordinary terminals. Use the mixed port for general HTTP(S) tools and socks5h where supported and needed. Preserve required exceptions for campus services, LAN, SSH and research jobs. Remove exceptions that bypass Claude routing.

14. Merge the relevant keys from claude-code.settings.example.json into the current user's Claude Code settings one by one. Preserve existing models, plugins, permissions and unrelated settings. Check CLAUDE_CONFIG_DIR, managed settings, project overrides and how Desktop launches Code.
In Claude Code, set HTTP_PROXY, HTTPS_PROXY and their lowercase forms to http://127.0.0.1:DEDICATED_PORT. Use ALL_PROXY and all_proxy for SOCKS-capable subprocesses. Keep only necessary loopback entries in NO_PROXY.

15. Enable sandbox.enabled and sandbox.failIfUnavailable. Disable allowUnsandboxedCommands, enableWeakerNetworkIsolation, network.allowLocalBinding and network.allowAllUnixSockets. Set network.httpProxyPort and network.socksProxyPort to the dedicated port.
Review excludedCommands, hooks, MCP, IDEs and external applications separately. A custom proxy takes over the relevant traffic filtering, so verify what it allows. If shell startup files force the ordinary port, preserve the dedicated proxy only in Code subprocesses carrying CLAUDE_CODE_PINNED_PROXY=1. Keep regular terminals on their original settings. Instructions in CLAUDE.md cannot enforce network restrictions.

If I use AdsPower for Claude, configure the dedicated proxy for the profile I specify and verify its exit. Record the previous settings. Use SOCKS5, 127.0.0.1 and the actual dedicated port (default 17897). If automatic setup is incomplete, follow the manual steps in the project README. Check the Check Proxy result, profile start page and exit chain in Clash. With No Proxy, IPv6 traffic outside TUN coverage can leave over a physical interface.
Guard only alerts for browsers. Avoid blanket routing of all AdsPower processes. A single IP query cannot establish the exit for every connection.

E. Integrate Guard

16. Use the bundled Guard 2.1.0-rc.1. The included template monitors Desktop, including its embedded Code routing, without independently killing CLI processes. It only warns for browsers. Preserve existing explicit target choices. Run preflight and installation from the project root.
For a first manual installation, copy settings.example.json to the local settings.json. For an existing configuration, merge individual fields. Use policy=tun, socketPath=auto and connectivity.enabled=false. Set the pinnedProxy fields port, group, allowedNodes and allowedNodeTypes to match the actual configuration. Use ["Vless"] for VLESS nodes.
The default action.mode is enforce. Guard can quit Claude when protection fails or verification remains unavailable. Remind me to save work before installation. Change to alert-only only if I explicitly ask. Check the installed version and directory first.
For an installed Desktop-only 1.2.2 with a matching global extension, follow the legacy migration instructions in README.md. Preview with ./Install.command --plan --adopt-legacy --skip-code and stop if validation fails. Keep custom SSH, Git and sandbox permissions private. Confirm that the dedicated port is unchanged. Never assume that reopening Desktop resumes a task.
For a standard v1.2.0 extension or an earlier preview, double-click the new Install.command to upgrade directly. Skip the manual upgrade steps if the automatic upgrade succeeds.
For a manual upgrade, update the Clash extension first. Guard reads ~/Library/Application Support/ClaudeProxyGuard/settings.json by default. A missing action.mode defaults to enforce and an existing explicit mode is preserved. Compare the installed settings with the mode and CLI monitoring flag shown by preflight. Run ./Install.command --upgrade --check and, if it passes, ./Install.command --upgrade to keep settings and logs. Never remove or overwrite an unverified installation or start two production services.

17. Before a fresh manual installation, run ./Install.command --check. Verify TUN, routing rules, listener ownership and the selected node. Run ./Install.command --guard-only only after preflight passes without warnings. Preflight allows a pending first connection. That confirms static checks and port ownership only. Report the listener binding as unverified until a connection confirms it.
Run ./Status.command and inspect pinnedPortStatus, systemPathStatus, browserStatus, actionPolicy, pinnedSelection and tun. listenerCheck=verified means the last observed connection had the expected binding. awaiting-connection means verification is pending. With a previously verified listener and an offline node or REJECT selection, protected-offline keeps processes running while waiting for recovery.
Keep the recheck and quit logic in place when verification is incomplete. Campus network fluctuations do not justify disabling checks. An offline label alone cannot prove direct traffic is blocked.

F. Verify offline and plan recovery

18. Use fictional nodes, loopback services, an isolated configuration and test doubles without public network access. Never open or sign in to real Claude for testing, try direct connections to Claude sites, turn off the real Clash instance or TUN, switch real Wi-Fi or stop existing tasks.
Run node --test Claude-Clash/test/rules.test.cjs from the project root. Validate temporary output with the matching Mihomo version in -t mode. Use only local read-only interfaces to inspect real runtime state. Keep real subscriptions, credentials, user paths and logs out of public files.

19. Verify all ten domain rules, the following UDP rejection rules, process paths, LAN exceptions, ten DNS entries, port ownership and the separation of regular terminals from Code subprocesses. Confirm that reloading twice adds no duplicates, losing the preferred node cannot select a backup automatically, losing all candidates leaves only REJECT and neither unknown nodes nor DIRECT can enter the selector.
Use a mock proxy to confirm that curl and Python requests fail when the proxy rejects HTTPS tunnels and when the port is closed. The direct test receiver must see zero requests.

20. Run a continuous test computation in the isolated environment. Simulate more than 30 seconds offline and recovery, then verify process identity and uninterrupted computation. Simulate a brief controller outage, recovery of an allowed node, DIRECT appearing in the group, a missing dedicated port, TUN off and incorrect rules. Check the Guard log.
Report what local checks verified, which real application paths remain untested and which external tools use independent networking. Do not promise zero leakage in every situation or guaranteed resumption of long requests.

21. Give me a redacted list of changes, actual ports, reasons for node selection, results, failed checks, backups and rollback steps for each change. If settings conflict or verification fails, restore the last verified configuration when safe. Otherwise, leave the affected Claude entry points disabled and explain why.
```

[Routing and verification](../README.md) · [Project home](../../README.md)
