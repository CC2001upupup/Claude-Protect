# Claude-Clash

为 [Claude-Guard 2.0.0](../Claude-Guard.md) 配置 Clash Verge Rev。下列提示词均可独立复制，按本机环境填写节点和端口。

**[完整迁移](prompts/full.md)** · **[只清理环境](prompts/cleanup.md)** · **[只配置 Clash 和 Guard](prompts/clash.md)**

## 先选节点，再套用脚本

1. 在目标 Mac 上检查当前启用的订阅。确认要保留的 VLESS 节点全名，同一组的主备节点应属于同一个编号。不同电脑可使用完全不同的名称。只有一个合格节点时只填一个。
2. 在项目根目录执行下方两条命令。它们只创建本机副本，已有文件会保留。

```sh
cp -n Claude-Clash/clash-verge.js Claude-Clash/clash-verge.local.js
cp -n settings.example.json settings.json
```

3. 编辑 `clash-verge.local.js` 顶部的 `CLAUDE_NODE_NAMES`，填入实际节点全名。同步填写根目录 `settings.json` 的 `pinnedProxy.allowedNodes`。名称必须逐字一致。脚本默认仅接纳 `config.proxies` 里唯一、无上游链的 VLESS 节点。使用其他协议时，同步修改 `CLAUDE_NODE_TYPES` 和 Guard 的 `pinnedProxy.allowedNodeTypes`。仅由 provider 动态提供的节点需要另行适配。未知名称、重名、协议不符或节点全部消失时，脚本排除相应成员，名单为空就只保留 `REJECT`。
4. 将本机副本放入 Clash Verge 的持久化扩展脚本。检查最终执行顺序，优先使用目标订阅的最后一层脚本。已有脚本时保留其主要逻辑，合并常量和辅助函数，确保仅有一个 `main` 入口。在其他自定义逻辑返回最终配置前调用 `applyClaudeProtection(config)`。同名组和同名监听器将被替换，先备份并确认它们属于本项目。
5. 在 Clash Verge 中启用系统代理、规则模式、TUN、自动路由和严格路由。检查最终规则、专用入口和 DNS。若有端口冲突，先停用候选配置，核对占用程序并同步换端口。严格路由等 TUN 选项由图形界面控制，脚本没有设置。若脚本执行报错，保持 Claude 关闭，先解决冲突。
6. 在当前用户的 Claude Code 设置中合并 [示例字段](claude-code.settings.example.json)，保留现有插件和模型设置。普通终端优先沿用自己的混合端口。若 zsh 会重设代理，仅为带 `CLAUDE_CODE_PINNED_PROXY=1` 标记的子环境保留专用端口。
7. 手选组以 `REJECT` 为首项。首次加载、原选择丢失或已选节点消失时，请手动选择可信节点，按 [Guard 使用说明](../Claude-Guard.md) 在项目根目录预检。在全新电脑安装前，请先保存工作。预检要求节点、规则、TUN 和端口归属全部通过且没有告警。还没有程序用过专用入口时显示待连接核验，允许安装。主动选了 `REJECT` 时预检会停止。

## 需要对应的设置

| 检查点 | Clash | Guard 或 Code |
| --- | --- | --- |
| 手选组 | `CLAUDE_PROXY_OR_BLOCK` | Guard 的 `pinnedProxy.group` |
| 精确节点名 | `CLAUDE_NODE_NAMES` | Guard 的 `pinnedProxy.allowedNodes`，只填实际节点，不填 `REJECT` |
| 专用端口 | `CLAUDE_PORT` 默认 17897 | Guard 的 `pinnedProxy.port`、Code 代理变量及两个沙箱代理端口 |
| 节点类型 | `CLAUDE_NODE_TYPES` 默认 `["vless"]` | Guard 的 `pinnedProxy.allowedNodeTypes` 默认 `["Vless"]`，注意首字母大写 |
| 受保护域名 | `CLAUDE_DOMAINS` | Guard 的 `protectedDomains`，不填写时使用相同的默认列表 |

代理地址请写 `127.0.0.1`，不要写 `localhost`。macOS 会先把 `localhost` 解析成 IPv6 的 `::1`，而专用入口只监听 IPv4，Guard 也只核验 IPv4 上的归属。

## AdsPower

**使用 AdsPower 的环境必须完成代理设置和出口验证。** [安装器](../README.md#adspower)可以通过本地 API 设置单个环境。未自动完成时须手动执行下面全部步骤。自动写入成功后仍须完成第 3、4 步。

只为需要使用 Claude 专用节点的环境设置代理。该环境交给代理的其他网站请求也会走同一个节点。Guard 不会自动更改 AdsPower 的设置。

1. 在「环境管理」中核对环境编号，记下原代理设置。打开该行的「修改代理」，选择「自定义」。
2. 代理类型选 `Socks5`，主机填 `127.0.0.1`，端口填 `17897`。如已换端口，填写本机的 `CLAUDE_PORT`。按本项目默认配置，账号和密码留空。
3. 点击「检查代理」，核对本次返回的 IP 和地区是否符合所选节点的预期。符合后保存。下次打开该环境时，再核对启动页的结果。
4. 检查期间，在 Clash 的「连接」中核对这次请求的入站端口和出口链。应从专用端口进入，经过 `CLAUDE_PROXY_OR_BLOCK`，使用当前选中的节点。`./查看状态.command` 显示 `verified-by-connection` 说明 Guard 观察到了专用入口的绑定，单凭此状态无法判断具体是哪个环境发起了连接。

选择「本地直连」时，环境没有指定代理。若 TUN 只接管了 IPv4，公网 IPv6 可能仍由物理网卡发出。即使 Clash 里有 IPv6 拒绝规则，也只能处理进入内核的连接。检测页只反映该次查询的出口，无法证明所有请求、WebRTC 或 UDP 都走同一路径。

撤销配置时，将该环境恢复为之前记录的代理设置。无需修改其他环境或整机 IPv6。

## 规则顺序

[扩展脚本](clash-verge.js) 把十条域名规则放在最前面，约束从系统代理和 TUN 进入的流量。专用入口直接绑定策略组，不经过这些规则。完整模板还包含代理组、监听器、UDP 拦截、进程规则和 DNS。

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

- **UDP**　专用组设置 `disable-udp: true`。内核遇到不支持 UDP 的出口时可能继续匹配，脚本随即用十条同后缀的 UDP 拒绝规则拦截。之后再处理 Claude 相关进程和路径，最后接回原有订阅规则。[Mihomo 规则优先级](https://wiki.metacubex.one/en/config/rules/) · [策略组参数](https://wiki.metacubex.one/en/config/proxy-groups/)
- **进程**　覆盖 Desktop、辅助进程、内置 Claude Code，以及 `~/.local` 和 Homebrew 安装的终端版。npm 版以 `node` 运行，只由域名规则保护，以免影响其他 Node 程序。
- **局域网**　Claude 进程访问局域网地址时直连，供本地 MCP 等服务使用，其他程序不受影响。专用入口不经过规则表，局域网例外对它无效。使用该入口的 Code 需把本地服务地址加入 `NO_PROXY` 和 `no_proxy`。
- **专用入口**　`claude-pinned-local` 只监听 `127.0.0.1`，关闭 UDP，并用 `proxy: CLAUDE_PROXY_OR_BLOCK` 直接绑定专用组。切到直连、全局模式或规则丢失时，该入口仍走专用组。经普通系统代理或 TUN 进入的连接由域名和进程规则选组，**仅在规则模式下有效**，所以务必保持规则模式。[Mihomo 监听器](https://wiki.metacubex.one/en/config/inbound/listeners/)
- **DNS**　脚本启用 fake-ip，并在缺少时补上用于解析节点域名的 `proxy-server-nameserver`。十个后缀使用 `https://1.1.1.1/dns-query#CLAUDE_PROXY_OR_BLOCK`。检查更具体的 DNS 规则、hosts、浏览器内置解析和后续扩展覆盖。脚本保留其他站点设置。[Mihomo DNS](https://wiki.metacubex.one/en/config/dns/) · [Clash Verge 扩展顺序](https://www.clashverge.dev/guide/extend.html)
- **命令沙箱**　HTTP 和 SOCKS 端口指向同一专用入口。自定义代理接管相应过滤工作。外部应用、部分工具和本地 MCP 服务需要分别核对。[Claude Code 沙箱范围](https://code.claude.com/docs/en/sandbox-reference) · [设置参考](https://code.claude.com/docs/en/settings-reference)

## 验收与回滚

在项目根目录使用 Node.js 18 或更新版本运行离线测试。测试仅构造虚拟配置，检查名单、UDP 拒绝顺序、进程路径、局域网例外、DNS、监听器冲突、重复加载和节点消失。

```sh
node --test Claude-Clash/test/rules.test.cjs
```

另用目标版本的 Mihomo 对临时配置执行 `-t`。使用 `python3 Tests/Integration/mihomo.py`（需要 Node.js 18 或更新版本）验证各模式下的实际出口、节点消失、入口被覆写和 UDP 分流异常。预检只读取控制接口，不主动发出连接。核对域名规则、两组端口的监听进程、实际策略组、DNS 和沙箱设置。实际故障测试需在禁止公网访问的替身环境完成。静态检查和回环测试不能证明真实外部应用在所有情形下都不会直连。

回滚前保存任务进度，避免 Claude 在切换期间发出请求。按备份还原扩展脚本、Code 设置及实际改过的 Shell 片段。核对恢复后的监听器、策略组和 Guard 设置一致，再恢复使用。若只执行了清理，按清理清单逐项恢复可还原的配置。
