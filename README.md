# Claude-Protect

## 2.1.0-rc.1 · macOS 长任务版

这个候选版面向在 Claude Desktop 内使用 Code 的用户。Clash 负责分流和拒绝连接，Guard 负责检查和响应。系统代理和 TUN 路径有检测时间差，无法承诺零直连。外部浏览器、独立程序和远端服务器有各自的网络路径。

- 网络波动时，Guard 并行读取规则和连接表，等待中的请求不计作失败。只有确认没有其他可用网络接口、之前的配置检查通过且同一内核和专用端口等条件仍成立时，才允许在读表超时期间持续离线等待。明确的直连风险优先处理。
- 只有 Guard 触发的 Desktop 退出才会安排重开。恢复检查要求系统代理、严格路由、TUN 路由、端口归属、规则和指定节点等连续通过至少 3 次，跨度至少 5 秒。手动关闭不会触发重开。**重开只恢复应用，不发送指令，也无法保证中断的任务续跑。**
- 新装模板开启 `reopenAfterProtection`，关闭单独终止 CLI 进程的选项。升级保留已有的显式设置。浏览器只提醒。独立 CLI 用户请核对 `targets.cli.enabled`。

### 从自定义 1.2.2 迁移

适用于使用全局保护脚本和独立订阅脚本的 Claude TUN Guard 1.2.2。先解压完整项目，在项目根目录执行预检。

```sh
./Install.command --plan --adopt-legacy --skip-code
```

预检不改配置。核对专用端口、原有节点和严格路由。若识别失败，保留原配置并人工核查。等长任务结束、保存工作并关闭 Claude 和相关标签页后，再执行升级并确认节点。升级会备份原文件，可能短暂中断网络。

```sh
./Install.command --auto --adopt-legacy --skip-code
./Status.command
```

这条迁移路径只接受原白名单中的节点，保留全局脚本，更新当前订阅的扩展。`--skip-code` 保留本机已有的 Code 代理、Git 和 SSH 设置，要求原端口与当前配置一致。更新订阅后再核对一次规则和节点。若状态为 `configured-awaiting-connection`，说明尚未观察到可验证端口绑定的连接。备份恢复见 [Backups and recovery](#backups-and-recovery)。

## New installations

Set up Clash Verge Rev routing and Claude-Guard 2.1.0-rc.1 for Claude Desktop and local Claude Code on macOS. Download and extract the whole project, then **double-click [Install.command](Install.command)**. The installer runs in Terminal and needs no Codex session or GUI automation.

> **Using AdsPower?** Complete [both profile checks](#adspower) for every profile you use with Claude. Installing Guard alone leaves browser setup unfinished.

## Install or upgrade

**Upgrading from v1.2.0 or an earlier preview?** Run the new `Install.command` directly. Keep the existing installation and extension in place. The installer recognizes the original templates with your node names and custom port, keeps the installed port and asks you to confirm trusted nodes. For a read-only preview, run `./Install.command --plan`. If the installer cannot recognize a customized extension, keep the file and follow the [manual upgrade guide](Claude-Guard.md#upgrade).

1. Install the Xcode Command Line Tools with `xcode-select --install` if needed. Activate your profile in Clash Verge Rev, select **Rule** mode and enable the system proxy, TUN and auto-route. Check that you have a standalone VLESS node you trust.
2. Save your work. Close Claude Desktop, Claude Code and Claude tabs. Double-click `Install.command`. Enter one node number, or two from a matching pair such as `1,2`. The first is preferred. You can switch to the second manually. Select only nodes you trust.
3. If you use AdsPower, enter the **profile ID** when prompted. Press Return to skip the automatic change and [configure it manually](#adspower) later. Review the plan and enter `y` to continue. Reloading Clash may briefly interrupt your connection.
4. The installer builds Guard locally, backs up your settings and integrates the rules into the active profile extension. It reloads Clash if needed, selects the preferred node, runs preflight checks and installs or upgrades the login service. If Claude Code is present, setup merges its proxy and sandbox settings. Double-click [Status.command](Status.command) to check the result.

**Waiting for a connection** means the static checks and port ownership passed. Guard still needs to observe a connection on the dedicated listener to verify its binding. The public exit IP remains unverified. The default `enforce` mode can quit Desktop. Independent Code process termination requires `targets.cli.enabled`. Browsers only receive warnings. Setup leaves the experimental firewall and system-wide IPv6 settings alone.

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

Clash routes or rejects connections. The Claude Code sandbox constrains the local commands it covers. When Guard detects a failure or cannot verify protection for a sustained period, the default template quits Claude Desktop. The template leaves independent CLI termination off. You can choose alert-only mode. For browsers, Guard always warns and leaves the browser open.

The dedicated listener binds directly to the dedicated group, including in Direct or Global mode. This applies to connections Claude Code or AdsPower sends to that listener. Desktop and browser connections using the system proxy or TUN rely on Rule mode and may connect directly before Guard reacts. Other apps, remote SSH hosts and some MCP tools use their own network paths.

Keep node names, subscriptions, real settings and backups local. The bundled node list starts empty. Until you configure it, the dedicated group contains only `REJECT`.
