# Cleanup prompt

Review old Claude data and proxy settings before migration. You can use this prompt independently with any previous proxy client.

```text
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
```

[Routing and verification](../README.md) · [Project home](../../README.md)
