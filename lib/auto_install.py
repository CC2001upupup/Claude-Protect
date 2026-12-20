#!/usr/bin/env python3
"""Interactive macOS installer. The existing zsh installer owns the LaunchAgent."""
import argparse
import fcntl
import http.client
import json
import os
from pathlib import Path
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
from datetime import datetime
from hashlib import sha256

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from setup_clash import (Controller, GROUP, LISTENER, ROOT, VERGE, SetupError, config_file, control_socket,
                         eligible_nodes, json_bytes, profile_script, read_selection, render, require, yaml_mapping)
import setup_ads


def directory(path):
    require(not path.is_symlink(), f"拒绝使用符号链接目录 {path.name}。")
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    require(path.is_dir() and path.stat().st_uid == os.getuid(), f"目录不属于当前用户 {path.name}。")
    return path


def backup_directory(support):
    root = directory(support / "ClaudeProtectBackups")
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S-")
    return Path(tempfile.mkdtemp(prefix=stamp, dir=root))


def atomic_write(path, data, mode):
    directory(path.parent)
    require(not path.is_symlink(), f"拒绝写入符号链接 {path.name}。")
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
        temp = Path(out.name)
        try:
            out.write(data)
            out.flush()
            os.fchmod(out.fileno(), mode)
            os.fsync(out.fileno())
            os.replace(temp, path)
        finally:
            temp.unlink(missing_ok=True)


class Changes:
    """Snapshot before rendering; never roll back over concurrent edits."""
    def __init__(self, home):
        self.home = home
        self.before = {}
        self.after = {}

    def watch(self, path, optional=False):
        require(not path.is_symlink(), f"不支持配置文件链接 {path.name}。")
        if optional and not path.exists():
            self.before[path] = (None, 0o600)
        else:
            self.before[path] = (config_file(path), stat.S_IMODE(path.stat().st_mode))
        return self.before[path][0]

    def unchanged(self, paths=None):
        for path in paths or self.before:
            data = self.before[path][0]
            require(not path.is_symlink() and (not path.exists() if data is None else config_file(path) == data),
                    f"准备期间 {path.name} 已变化，请重新运行安装。")

    def backup(self, dest):
        manifest = {}
        for path, (data, mode) in self.before.items():
            rel = path.relative_to(self.home)
            manifest[str(rel)] = None
            if data is not None:
                saved = dest / rel
                atomic_write(saved, data, 0o600)
                require(saved.read_bytes() == data, "备份校验失败。")
                manifest[str(rel)] = {"mode": oct(mode), "sha256": sha256(data).hexdigest()}
        atomic_write(dest / "manifest.json", json_bytes(manifest), 0o600)

    def write(self, path, data):
        self.unchanged([path])
        if self.before[path][0] == data:
            return
        self.after[path] = data
        atomic_write(path, data, 0o600)

    def restore(self):
        failed = []
        for path, updated in reversed(list(self.after.items())):
            prior, mode = self.before[path]
            try:
                if not path.exists() and prior is None and not path.is_symlink():
                    continue
                current = config_file(path)
                if current == prior:
                    continue
                require(current == updated, "配置已被其他程序修改。")
                if prior is None:
                    path.unlink()
                else:
                    atomic_write(path, prior, mode)
            except (OSError, SetupError):
                failed.append(path.name)
        return failed


def update_fields(existing, template):
    require(isinstance(existing, dict), "配置中原有字段不是 JSON 对象，请手动检查。")
    for k, v in template.items():
        if isinstance(v, dict):
            update_fields(existing.setdefault(k, {}), v)
        else:
            existing[k] = v
    return existing


def code_settings(previous, port):
    sample = (ROOT / "Claude-Clash/claude-code.settings.example.json").read_text()
    settings = json.loads(previous) if previous is not None else {}
    result = update_fields(settings, json.loads(sample.replace("17897", str(port))))
    return previous if previous is not None and result == json.loads(previous) else json_bytes(result)


def guard_settings(previous, names, port, sock):
    settings = json.loads(previous if previous is not None else config_file(ROOT / "settings.example.json"))
    pin = settings.get("pinnedProxy", {})
    require(settings.get("policy", "tun") == "tun" and pin.get("group") == GROUP
            and not settings.get("protectedDomains") and not pin.get("allowDialerProxy")
            and pin.get("allowedNodeTypes", ["Vless"]) == ["Vless"]
            and pin.get("allowedGroupTypes", ["Selector"]) == ["Selector"]
            and pin.get("nodeType", "Vless") == "Vless",
            "检测到非标准 Guard 策略或节点协议，请使用手动升级入口，避免覆盖自定义策略。")
    pin.update(allowedNodes=names, port=port)
    settings["socketPath"] = str(sock)
    return json_bytes(settings)


def free_port(port):
    result = subprocess.run(["/usr/sbin/netstat", "-an", "-p", "tcp"], capture_output=True, text=True, check=True)
    return not any("LISTEN" in line and len(line.split()) > 3 and line.split()[3].endswith(f".{port}")
                   for line in result.stdout.splitlines())


def validate_core(config, base, work):
    # Only parse a private candidate; never start the real core or refresh providers here.
    program = Path("/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo")
    if not program.is_file():
        program = Path.home() / "Applications/Clash Verge.app/Contents/MacOS/verge-mihomo"
    require(program.is_file(), "未找到 Clash Verge 随附的稳定版 Mihomo，无法预检配置。")
    folder = work / "candidate"
    folder.mkdir(mode=0o700)
    for name in ["Country.mmdb", "ASN.mmdb", "geosite.dat", "geoip.dat"]:
        for source in (base / name, program.parents[1] / "Resources/resources" / name):
            if source.is_file() and not source.is_symlink():
                shutil.copyfile(source, folder / name)
                break
    target = folder / "config.yaml"
    target.write_bytes(config)
    result = subprocess.run([str(program), "-t", "-d", str(folder), "-f", str(target)],
                            capture_output=True, timeout=45)
    require(result.returncode == 0, "Mihomo 无法校验独立的候选配置。若订阅引用外部文件，请手动配置。")


def build_guard(work):
    print("正在编译和自检 Guard，此时尚未修改 Clash。", flush=True)
    script = 'set -euo pipefail; source "$1/lib/common.zsh"; guard_build "$1" "$2/claude-proxy-guard"'
    subprocess.run(["/bin/zsh", "-f", "-c", script, "build-guard", str(ROOT), str(work)], check=True)


def snapshot(binary, settings):
    return json.loads(subprocess.check_output([str(binary), "--config", str(settings), "--status"],
                                              stderr=subprocess.DEVNULL, timeout=15))


def confirm_idle(work, core):
    # In particular, do not enable enforcement or change routes under a running Claude Code task.
    report = snapshot(work / "claude-proxy-guard", work / "observe.json")
    require(report["corePeerPID"] == core.pid and report["clashRunning"] and report["tun"],
            "Guard 无法核实当前 Clash、内核或 TUN，请先检查系统设置。")
    require(not report["claudeRunning"] and not report["claudeCLIProcesses"] and not report["browsersUsingClaude"],
            "请先保存任务并关闭 Claude Desktop、Claude Code 及 Claude 网页，再重试。")
    domains = report["protectedDomains"]
    for item in core.request("/connections").get("connections") or []:
        meta = item["metadata"]
        hosts = [str(meta.get(k, "")).lower().rstrip(".") for k in ("host", "sniffHost")]
        require(not any(host == d or host.endswith("." + d) for host in hosts for d in domains),
                "内核仍有 Claude 连接，请先关闭这些连接所属的应用。")


def install_guard(work, upgrade):
    command = ["/bin/zsh", "-f", str(ROOT / "安装.command"), f"--setup-dir={work}"]
    if upgrade:
        command.extend(["--upgrade", "--reset-settings"])
    subprocess.run(command, check=True)


class Installation:
    def __init__(self, home, core, port=None, skip_code=False):
        self.support = home / "Library/Application Support"
        self.base = self.support / VERGE
        self.guard = self.support / "ClaudeProxyGuard"
        self.core = core
        self.changes = Changes(home)
        watch = self.changes.watch
        require(not self.base.is_symlink() and not self.guard.is_symlink(), "不支持链接的应用数据目录。")
        self.profiles = self.base / "profiles.yaml"
        profiles = yaml_mapping(watch(self.profiles))
        self.script = profile_script(self.base, profiles)
        self.source = watch(self.script).decode()
        self.runtime = self.base / "clash-verge.yaml"
        self.raw = watch(self.runtime)
        self.config = yaml_mapping(self.raw)
        self.mixed = self.config["mixed-port"]
        self.previous = watch(self.guard / "settings.json", optional=True)
        self.upgrade = self.guard.exists()
        agent = home / "Library/LaunchAgents/local.claude-proxy-guard.plist"
        agent_data = watch(agent, optional=True)
        require(self.upgrade == (self.previous is not None) == (agent_data is not None),
                "已有 Guard 安装不完整，请检查安装目录和启动项。")
        if self.upgrade:
            watch(self.guard / "claude-proxy-guard")
            watch(self.guard / "VERSION")
            watch(self.guard / "ClaudeProxyGuard.swift", optional=True)
            watch(self.guard / "settings.json.bak", optional=True)
        elif (ROOT / "settings.json").exists():
            self.previous = config_file(ROOT / "settings.json")
        settings = json.loads(self.previous or b"{}")
        pin = settings.get("pinnedProxy", {})
        self.port = port if port is not None else pin.get("port", 17897)
        require(type(self.port) is int and 1 <= self.port <= 65535 and self.port != self.mixed,
                "专用端口不可用或与混合端口冲突。")
        self.mode = settings.get("action", {}).get("mode", "enforce")
        self.proxies = self.check_state()
        self.candidates = eligible_nodes(self.config, self.proxies)
        self.old_selection = self.proxies.get(GROUP, {}).get("now")
        self.code_path = None
        if not skip_code and (os.environ.get("CLAUDE_CONFIG_DIR") or (home / ".claude").is_dir()
                              or (home / ".local/bin/claude").is_file() or shutil.which("claude")):
            code_dir = Path(os.environ.get("CLAUDE_CONFIG_DIR") or home / ".claude").expanduser()
            require(code_dir.is_absolute() and home in code_dir.resolve().parents and not code_dir.is_symlink()
                    and code_dir.resolve() == code_dir, "Claude Code 设置目录不在主目录内或包含链接，请手动配置。")
            self.code_path = code_dir / "settings.json"
            require(self.code_path not in self.changes.before and self.code_path != ROOT / "settings.json",
                    "Claude Code 目录与 Guard 设置冲突。")
            self.code_data = code_settings(watch(self.code_path, optional=True), self.port)

    def check_state(self):
        live = self.core.request("/configs")
        require(live.get("mode", "").lower() == "rule" and self.config.get("mode", "").lower() == "rule"
                and live.get("mixed-port") == self.mixed and live.get("ipv6") == self.config.get("ipv6", False),
                "请先在 Clash Verge 选择规则模式，确认当前订阅已激活。")
        require(all(c.get("tun", {}).get("enable") and c["tun"].get("auto-route")
                    for c in (live, self.config)), "请先在 Clash Verge 开启 TUN 和自动路由。")
        require(self.config.get("profile", {}).get("store-selected") is not False,
                "当前配置禁止保存所选节点，请先开启 store-selected。")
        proxies = self.core.proxies()
        require((GROUP in proxies) == any(g.get("name") == GROUP for g in self.config.get("proxy-groups", [])),
                "生效的专用组与运行文件不一致，请先在 Clash 中重新激活订阅。")
        return proxies

    def choose(self, ask=input):
        print("以下为订阅和内核中同名、无上游代理的 VLESS 节点。请自行确认可信出口。")
        for i, name in enumerate(self.candidates, 1):
            status = "（当前专用节点）" if self.old_selection == name else ""
            if self.proxies[name].get("alive") is False:
                status += "（报告离线）"
            print(f"  {i}. {name}{status}")
        if self.old_selection == "REJECT":
            print("专用组当前为 REJECT，只有明确选择并确认后才会更改。")
        answer = ask("输入首选节点编号，可加逗号和同组备用编号（回车退出） ")
        require(answer.strip(), "已取消。")
        self.names = read_selection(answer, self.candidates)
        require(self.proxies[self.names[0]].get("alive") is not False, "首选节点报告离线，未作更改。")

    def prepare(self, work):
        if not any(l.get("name") == LISTENER and l.get("port") == self.port for l in self.config.get("listeners", [])):
            require(free_port(self.port), "专用端口已被占用，请用 --auto --port 指定空闲端口。")
        self.extension, candidate = render(self.config, self.source, self.names, self.port)
        self.payload = json_bytes(candidate) if candidate != self.config else self.raw
        self.reload = self.payload != self.raw
        self.settings = guard_settings(self.previous, self.names, self.port, self.core.path)
        (work / "settings.json").write_bytes(self.settings)
        observe = json.loads(self.settings)
        observe["connectivity"] = {"enabled": False}
        observe.setdefault("targets", {}).setdefault("cli", {})["enabled"] = True
        (work / "observe.json").write_bytes(json_bytes(observe))
        validate_core(self.payload, self.base, work)

    def apply(self, work, backup, install=None):
        changes = self.changes
        current = self.check_state()
        require(current.get(GROUP, {}).get("now") == self.old_selection
                and current.get(self.names[0], {}).get("alive") is not False
                and set(self.names) <= set(eligible_nodes(self.config, current)), "节点或专用组选择已变化，请重新确认。")
        changes.unchanged()
        changes.backup(backup)
        touched = False
        try:
            changes.unchanged()
            changes.write(self.script, self.extension)
            if self.reload:
                changes.write(self.runtime, self.payload)
                touched = True
                self.core.reload(self.payload)
            if self.core.proxies().get(GROUP, {}).get("now") != self.names[0]:
                touched = True
                self.core.select(self.names[0])
            self.core.verify(self.names[0], self.names, self.mixed)
            require(config_file(self.runtime) == self.payload and config_file(self.script) == self.extension,
                    "重载期间 Clash 覆写了候选配置，无法安全继续。")
            if self.code_path:
                changes.write(self.code_path, self.code_data)
            (install or install_guard)(work, self.upgrade)
        except BaseException:
            failed = changes.restore()
            if touched:
                try:
                    require(self.runtime.name not in failed and self.script.name not in failed, "文件已变化。")
                    if self.reload:
                        self.core.reload(self.raw)
                    if self.old_selection:
                        self.core.select(self.old_selection)
                    require(self.core.proxies().get(GROUP, {}).get("now") == self.old_selection,
                            "无法确认恢复后的专用组。")
                except (SetupError, OSError, ValueError, KeyError, http.client.HTTPException):
                    failed.append("Mihomo")
            if failed:
                print("部分回滚无法确认，请保持 Claude 关闭并核对备份。涉及 " + "、".join(failed), file=sys.stderr)
            else:
                print("已回滚本次写入的 Clash 和 Claude Code 配置。", file=sys.stderr)
            raise


def arguments(argv):
    parser = argparse.ArgumentParser(prog="./安装.command", description="自动配置当前 Clash Verge 订阅并安装或升级 Claude-Guard。",
                                     epilog="原 Guard 入口仍支持 --guard-only、--check、--upgrade [--check] [--reset-settings]。")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--auto", action="store_true", help="完整交互安装（双击时默认）")
    mode.add_argument("--plan", action="store_true", help="只读预览，不重载、不安装、不调用 AdsPower")
    mode.add_argument("--adspower", metavar="ID", help="只为指定的 AdsPower 环境设置已安装的专用代理")
    parser.add_argument("--port", type=int, help="首次安装时指定专用端口，默认 17897")
    parser.add_argument("--skip-code", action="store_true", help="保留当前 Claude Code 设置")
    parser.add_argument("--ads-id", help="安装完成后处理的 AdsPower 环境 ID")
    parser.add_argument("--ads-port", type=int, default=50325, help="AdsPower 本地 API 端口，默认 50325")
    args = parser.parse_args(argv)
    if args.adspower is not None and (not args.adspower or args.ads_id or args.skip_code or args.port is not None):
        parser.error("--adspower ID 仅可配合 --ads-port 使用")
    if args.plan and args.ads_id:
        parser.error("--plan 不访问 AdsPower，请去掉 --ads-id")
    if not 1 <= args.ads_port <= 65535:
        parser.error("AdsPower API 端口必须在 1 至 65535 之间")
    return args


def summary(plan):
    print(f"将沿用普通端口 {plan.mixed}，专用端口为 127.0.0.1:{plan.port}。")
    print(f"订阅级脚本 {plan.script.name}。Guard 将{'升级' if plan.upgrade else '首次安装'}，模式 {plan.mode}。")
    if plan.code_path:
        print(f"将合并代理和沙箱设置到 {plan.code_path}，替换代理变量、沙箱端口及命令例外列表。其他字段保留。")
    else:
        print("跳过 Claude Code 用户配置。")
    print("不会启用实验性防火墙或修改全机 IPv6。")


def main(argv):
    args = arguments(argv)
    require(sys.platform == "darwin" and os.geteuid() != 0, "请由当前登录的 macOS 用户运行，不要使用 sudo。")
    os.umask(0o077)
    home = Path.home()
    support = home / "Library/Application Support"
    core = Controller(control_socket())
    with tempfile.TemporaryDirectory(prefix="claude-protect-", dir="/tmp") as folder:
        work = Path(folder)
        if args.adspower:
            guard = support / "ClaudeProxyGuard"
            require(not guard.is_symlink(), "无法确认 Guard 安装目录。")
            settings = json.loads(config_file(guard / "settings.json"))
            settings["connectivity"] = {"enabled": False}
            settings["socketPath"] = str(core.path)
            (work / "observe.json").write_bytes(json_bytes(settings))
            core.request("/configs")
            report = snapshot(guard / "claude-proxy-guard", work / "observe.json")
            require(report["corePeerPID"] == core.pid and report["pinnedGroup"] == GROUP
                    and report["decision"] in ("protected", "configured-awaiting-connection")
                    and report["pinnedPortStatus"]["ownedByCore"] and not report.get("warning")
                    and not report.get("offlineReason"), "专用入口未通过 Guard 检查，请先修复 Clash。")
            dest = backup_directory(support)
            print(f"本次备份目录 {dest}")
            return setup_ads.run(args.adspower, args.ads_port, report["pinnedPort"], dest)

        plan = Installation(home, core, args.port, args.skip_code)
        summary(plan)
        if args.plan:
            print(f"发现 {len(plan.candidates)} 个候选节点。仅用第一个节点校验模板，不变更实际选择。")
            plan.names = plan.candidates[:1]
            plan.prepare(work)
            print("候选配置解析通过。未写入配置，未重载 Clash，未安装 Guard。")
            setup_ads.instructions(plan.port)
            return 0

        plan.choose()
        uid = args.ads_id
        if uid is None and any((d / "AdsPower Global.app").exists() for d in (Path("/Applications"), home / "Applications")):
            uid = input("要配置的 AdsPower 环境 ID（直接回车则稍后手动完成） ").strip()
        plan.prepare(work)
        print("首选节点 " + plan.names[0])
        if len(plan.names) == 2:
            print("备用节点 " + plan.names[1] + "，仅手动选择，不自动切换。")
        print("安装会备份当前配置，按需重载 Clash，可能短暂断网。请先保存任务并关闭 Claude 和相关网页。")
        if plan.mode == "enforce":
            print("强制模式在保护失效时会退出 Claude Desktop 和 Code。浏览器只提醒。")
        require(input("按以上计划安装？[y/N] ").strip().lower() == "y", "已取消，未写入配置。")
        build_guard(work)
        subprocess.run([str(work / "claude-proxy-guard"), "--config", str(work / "settings.json"),
                        "--validate-config"], check=True)
        confirm_idle(work, core)
        dest = backup_directory(support)
        print(f"备份目录 {dest}", flush=True)
        # Serialize setup runs for this subscription. Recheck file contents after taking the lock.
        with plan.profiles.open("rb") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise SetupError("已有安装流程正在修改此订阅。")
            plan.apply(work, dest)
        print(f"Guard 已安装并通过检查。专用代理为 127.0.0.1:{plan.port}。")
        if plan.code_path:
            print("如终端启动脚本会重设代理，请按 Claude-Clash/README.md 检查 Code 子环境。")
        if uid:
            return setup_ads.run(uid, args.ads_port, plan.port, dest)
        setup_ads.instructions(plan.port)
        return 0


if __name__ == "__main__":
    def interrupted(*_):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGHUP, interrupted)
    try:
        sys.exit(main(sys.argv[1:]))
    except SetupError as exc:
        print(f"安装停止。{exc}", file=sys.stderr)
    except (KeyboardInterrupt, EOFError):
        print("操作已取消。", file=sys.stderr)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, http.client.HTTPException, subprocess.SubprocessError) as exc:
        print(f"安装未完成（{type(exc).__name__}）。请核对订阅格式、本地接口、编译工具和上方提示。", file=sys.stderr)
    sys.exit(1)
