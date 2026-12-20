# Claude-Protect

在 Mac 上为 Claude Desktop 和本地 Claude Code 配置 Clash Verge Rev 分流与 Claude-Guard 2.0.0。**双击 [安装.command](安装.command)** 即可开始，不需要 Codex 或界面自动化。

> **用 AdsPower 访问 Claude 的用户必须完成[环境代理设置和出口检查](#adspower)。** Guard 安装成功不代表浏览器环境已配置。若自动配置未完成，请先按下方步骤手动设置，核对出口后再访问 Claude。

## 一键安装

**从 v1.2.0 升级**也直接双击新版 `安装.command`。使用原版扩展、仅填写节点名或更改专用端口的用户无需先换脚本或卸载。安装器沿用已安装的端口，仍需确认可信节点。想先预览，可运行 `./安装.command --plan`。如果提示扩展无法识别，请保留原文件并按[手动升级说明](Claude-Guard.md#升级)核对自定义内容。

1. 下载并解压整个项目。准备好 Xcode Command Line Tools（可在终端运行 `xcode-select --install`）。在 Clash Verge Rev 中激活订阅，选择规则模式，开启系统代理、TUN 和自动路由。确认订阅中有你信任的独立 VLESS 节点。
2. 保存工作并关闭 Claude Desktop、Claude Code 和相关网页。双击 `安装.command`。终端会列出合格节点。输入一个编号，或输入同一组的两个编号（例如 `1,2`）。第一个是首选，另一个只供手动切换。不要选择不认识的节点。
3. 如果使用 AdsPower，按提示填写要配置的**环境 ID**。也可以回车跳过自动写入，改为[手动完成](#adspower)。核对安装计划后输入 `y`。重载 Clash 可能短暂中断网络。
4. 安装器在本机编译 Guard，备份配置，再将保护逻辑合入当前订阅的扩展脚本。按需重载并选中首选节点，通过 Guard 预检后安装或升级登录启动项。已有 Claude Code 时会合并代理和沙箱设置。通过 [查看状态.command](查看状态.command) 查看结果。

**待连接核验**表示静态检查和端口归属通过，Guard 还没观察到经专用入口建立的连接。不要把它当作出口验证成功。默认强制模式在保护失效时可能退出 Claude Desktop 和 Code，对浏览器只提醒。安装器不启用实验性防火墙，不修改全机 IPv6。

## AdsPower

**每个用于 Claude 的环境都必须单独完成以下两步。** 其他环境可以保持原配置。

1. **设置专用代理。** 自动配置只处理明确指定、已关闭且原来使用本地直连的环境。需运行 AdsPower Global 并允许本地 API，默认端口为 `50325`。启用鉴权时，在终端的隐藏输入提示中填写 API Key，不要写进脚本。安装器只回读代理设置，不打开环境。缺少 API 权限、未提供 ID、已有其他代理、回读失败或跳过自动配置时，必须在「环境管理」找到目标环境，点击「修改代理」→「自定义」，填写下表。

   | 字段 | 值 |
   | --- | --- |
   | 代理类型 | `Socks5` |
   | 主机 | `127.0.0.1` |
   | 端口 | `17897`，换过端口时以安装结果为准 |
   | 账号、密码 | 默认均留空 |

2. **验证出口。** 即使自动回读成功，也必须点击「检查代理」，确认本次 IP 和地区符合所选节点预期。保存后再核对环境启动页和 Clash「连接」中的专用端口及 `CLAUDE_PROXY_OR_BLOCK` 出口链。检测失败或地区不符时，先停止使用该环境，按[排查步骤](Claude-Clash/README.md#adspower)检查。不要切回「本地直连」继续访问。

本地直连可能让未被 TUN 接管的 IPv6 走物理网卡。一次 IP 检测只验证该次请求，不能证明所有连接都经过专用入口。Guard 不会自动关闭浏览器。

## 终端选项

在项目根目录运行。日常安装只需第一条命令，也可双击。

| 命令 | 用途 |
| --- | --- |
| `./安装.command` | 交互式自动安装或升级，等同于 `--auto` |
| `./安装.command --plan` | 只读预览和候选配置校验，不重载、不安装、不请求 AdsPower |
| `./安装.command --auto --port 18997` | 首次安装时指定另一个空闲专用端口 |
| `./安装.command --auto --skip-code` | 不修改 Claude Code 设置 |
| `./安装.command --auto --ads-id 环境ID` | 完成 Guard 安装后，为指定 AdsPower 环境配置专用端口 |
| `./安装.command --adspower 环境ID` | 安装后单独配置一个环境，不重载 Clash。可加 `--ads-port 端口` |
| `./安装.command --guard-only` | 使用手工准备的项目 `settings.json`，仅首次安装 Guard |
| `./安装.command --check` / `./安装.command --upgrade --check` | 仅预检已手动配置的 Clash 和 Guard。升级用法见 [Guard 说明](Claude-Guard.md) |

自动模式使用系统 Python 3、Ruby 和 JavaScriptCore，无需安装 Node 或 pip 包。它只支持当前用户独立的订阅扩展脚本和可直接识别的 VLESS 实体节点。共享脚本、仅由 provider 提供的节点、非标准策略或文件冲突需[手动配置](Claude-Clash/README.md)。已有脚本的入口须为 `function main`。自动模式不会执行订阅原始脚本做预演，保留原逻辑，并用当前已生成的配置构造候选。下次订阅刷新后，请再核对专用组、节点与入口。

## 备份和恢复

安装前的备份位于 `~/Library/Application Support/ClaudeProtectBackups/` 下的独立目录。终端会打印具体路径。备份含私人订阅信息，请勿分享。自动安装失败时会尝试恢复本次写入的文件及重载前的运行配置。若文件已被其他程序改写，安装器会保留新内容并提示手动核对。

如需撤销，先退出相关应用，运行 [卸载.command](卸载.command) 停用 Guard，再按备份中的 `manifest.json` 还原本次修改的订阅脚本和 Claude Code 设置，重新激活订阅。不要用旧订阅覆盖之后的更新。AdsPower 在 Guard 安装后单独处理，失败不撤销 Guard。显式要求配置 AdsPower 而未完成时，命令返回 `2`。恢复该环境请核对原代理，自动修改前的本地直连状态记录在 `adspower-before.json`。

## 选择入口

| 你要做什么 | 直接打开 |
| --- | --- |
| 换电脑，清理旧环境并配置整套保护 | [一键复制完整提示词](Claude-Clash/prompts/full.md) |
| 只清理 Claude 登录、缓存和旧代理残留 | [环境清理提示词](Claude-Clash/prompts/cleanup.md) |
| 已有可用订阅，只配置 Clash 与 Guard | [Clash 完整提示词](Claude-Clash/prompts/clash.md) |
| 手工配置分流或检查实际规则 | [规则说明](Claude-Clash/README.md) · [扩展脚本](Claude-Clash/clash-verge.js) |
| 配置 Claude Code 的命令沙箱 | [可合并的设置示例](Claude-Clash/claude-code.settings.example.json) |
| 让指定的 AdsPower 环境使用 Claude 专用入口 | [设置 SOCKS5 并核对出口](Claude-Clash/README.md#adspower) |
| 安装、检查或卸载 Guard | [Guard 使用说明](Claude-Guard.md) · [设置模板](settings.example.json) |

## 使用范围

Clash 负责转发或拒绝连接。Claude Code 沙箱约束其覆盖的本地命令。保护失效或持续无法核验时，Guard 默认退出 Claude Desktop 和 Claude Code，可改为仅提醒。对浏览器始终只提醒。

专用入口直接绑定专用组。切到直连或全局模式时，Claude Code 或 AdsPower 交给该入口的连接仍走专用组。经系统代理或 TUN 的 Desktop 和浏览器连接依赖规则模式，可能在 Guard 作出响应前直连。其他应用、远端 SSH 主机和部分 MCP 工具有各自的网络路径。Guard 不能保证全机流量都经过专用入口。

个人节点名、订阅、真实配置和备份应只保存在本机。仓库提供的脚本默认节点名单为空，首次配置前专用组只能选择 `REJECT`。
