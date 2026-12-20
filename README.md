# Claude-Protect

Set up Clash Verge Rev routing and Claude-Guard 2.0.0 for Claude Desktop and local Claude Code on macOS. Download and extract the whole project, then **double-click [Install.command](Install.command)**. The installer runs in Terminal and needs no Codex session or GUI automation.

> **Using AdsPower?** Complete [both profile checks](#adspower) for every profile you use with Claude. Installing Guard alone leaves browser setup unfinished.

## Install or upgrade

**Upgrading from v1.2.0 or an earlier preview?** Run the new `Install.command` directly. Keep the existing installation and extension in place. The installer recognizes the original templates with your node names and custom port, keeps the installed port and asks you to confirm trusted nodes. For a read-only preview, run `./Install.command --plan`. If the installer cannot recognize a customized extension, keep the file and follow the [manual upgrade guide](Claude-Guard.md#upgrade).

1. Install the Xcode Command Line Tools with `xcode-select --install` if needed. Activate your profile in Clash Verge Rev, select **Rule** mode and enable the system proxy, TUN and auto-route. Check that you have a standalone VLESS node you trust.
2. Save your work. Close Claude Desktop, Claude Code and Claude tabs. Double-click `Install.command`. Enter one node number, or two from a matching pair such as `1,2`. The first is preferred. You can switch to the second manually. Select only nodes you trust.
3. If you use AdsPower, enter the **profile ID** when prompted. Press Return to skip the automatic change and [configure it manually](#adspower) later. Review the plan and enter `y` to continue. Reloading Clash may briefly interrupt your connection.
4. The installer builds Guard locally, backs up your settings and integrates the rules into the active profile extension. It reloads Clash if needed, selects the preferred node, runs preflight checks and installs or upgrades the login service. If Claude Code is present, setup merges its proxy and sandbox settings. Double-click [Status.command](Status.command) to check the result.

**Waiting for a connection** means the static checks and port ownership passed. Guard still needs to observe a connection on the dedicated listener to verify its binding. The public exit IP remains unverified. The default `enforce` mode can quit Claude Desktop and Code after a failure. Browsers only receive warnings. Setup leaves the experimental firewall and system-wide IPv6 settings alone.

## AdsPower

**Complete both steps for every profile you use with Claude.** Leave unrelated profiles unchanged.

1. **Set the dedicated proxy.** Automatic setup only changes the specified, closed profile if it currently uses **No Proxy**. Run AdsPower Global and allow access to its local API (default port `50325`). If authentication is enabled, enter your API key at the hidden prompt. Keep it out of scripts. The installer reads back the saved proxy settings without opening the profile.

   If you skip this step, lack API access, omit the ID, already have another proxy or cannot confirm the saved settings, open the profile in AdsPower, edit its proxy and choose **Custom**.

   | Field | Value |
   | --- | --- |
   | Proxy type | `SOCKS5` |
   | Host | `127.0.0.1` |
   | Port | `17897` or the dedicated port shown by the installer |
   | Username and password | Leave both blank by default |

2. **Verify the exit.** Even if the installer confirmed the saved settings, click **Check Proxy** and compare the IP and region with your chosen node. Save the profile and check the start page. In Clash **Connections**, verify the dedicated port and the route through `CLAUDE_PROXY_OR_BLOCK`. If the check fails or the region is wrong, stop using the profile and [troubleshoot the connection](Claude-Clash/README.md#adspower). Keep **No Proxy** off.

With **No Proxy**, IPv6 connections outside TUN coverage can leave through a physical interface. An IP check verifies that single request. Other connections can take different routes. Guard will leave the browser open.

## Terminal options

Run these commands from the project root. Double-clicking the installer runs the first command.

| Command | Effect |
| --- | --- |
| `./Install.command` | Install or upgrade interactively. Equivalent to `--auto`. |
| `./Install.command --plan` | Preview and validate without writing settings, reloading Clash, installing Guard or calling AdsPower. |
| `./Install.command --auto --port 18997` | Use another available dedicated port on first install. |
| `./Install.command --auto --skip-code` | Keep Claude Code settings unchanged. |
| `./Install.command --auto --ads-id PROFILE_ID` | Configure one AdsPower profile after installing Guard. |
| `./Install.command --adspower PROFILE_ID` | Configure a profile separately without reloading Clash. Optionally specify `--ads-port PORT`. |
| `./Install.command --guard-only` | First-time Guard installation using a manually prepared `settings.json`. |
| `./Install.command --check` or `./Install.command --upgrade --check` | Run preflight checks on a manual setup. See the [Guard guide](Claude-Guard.md). |

Automatic setup uses system Python 3, Ruby and JavaScriptCore. It needs no Node.js or pip packages. It supports an extension dedicated to the active profile and standalone VLESS nodes that can be identified directly. Use [manual setup](Claude-Clash/README.md) for shared scripts, provider-only nodes, custom policies or file conflicts.

Existing scripts need a standard `function main`. The installer preserves that logic and builds a candidate from the current runtime configuration without running the original subscription script during preview. Check the group, nodes and listener again after the next subscription refresh.

## Backups and recovery

Setup prints the path to a private backup under `~/Library/Application Support/ClaudeProtectBackups/`. Backups can contain subscription credentials. Keep them private. If setup fails, it tries to restore its changes and the previous runtime configuration. If another program edited a file in the meantime, setup keeps the new contents and asks you to review the file.

To undo setup, close affected applications and run [Uninstall.command](Uninstall.command) to disable Guard. Use `manifest.json` in the backup to restore the affected extension and Claude Code settings, then reactivate the profile. Preserve any subsequent subscription updates.

AdsPower setup runs separately after Guard installation. An AdsPower failure leaves Guard installed. If you explicitly requested profile setup and it did not finish, the installer returns exit code `2`. Check the original proxy before restoring a profile. Automatic setup records its previous **No Proxy** state in `adspower-before.json`.

## Guides and templates

| Task | Resource |
| --- | --- |
| Move to another Mac and clean up the old setup | [Full migration prompt](Claude-Clash/prompts/full.md) |
| Review old Claude sessions, caches and proxy settings | [Cleanup prompt](Claude-Clash/prompts/cleanup.md) |
| Set up Clash and Guard with an existing subscription | [Clash and Guard prompt](Claude-Clash/prompts/clash.md) |
| Configure or inspect the routing rules | [Routing guide](Claude-Clash/README.md) · [Extension](Claude-Clash/clash-verge.js) |
| Configure the Claude Code command sandbox | [Settings to merge](Claude-Clash/claude-code.settings.example.json) |
| Connect an AdsPower profile through the dedicated listener | [SOCKS5 and exit checks](Claude-Clash/README.md#adspower) |
| Install, inspect or remove Guard | [Guard guide](Claude-Guard.md) · [Settings template](settings.example.json) |

## Coverage

Clash routes or rejects connections. The Claude Code sandbox constrains the local commands it covers. When Guard detects a failure or cannot verify protection for a sustained period, the default policy quits Claude Desktop and Claude Code. You can choose alert-only mode. For browsers, Guard always warns and leaves the browser open.

The dedicated listener binds directly to the dedicated group, including in Direct or Global mode. This applies to connections Claude Code or AdsPower sends to that listener. Desktop and browser connections using the system proxy or TUN rely on Rule mode and may connect directly before Guard reacts. Other apps, remote SSH hosts and some MCP tools use their own network paths.

Keep node names, subscriptions, real settings and backups local. The bundled node list starts empty. Until you configure it, the dedicated group contains only `REJECT`.
