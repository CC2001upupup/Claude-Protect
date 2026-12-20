"""Clash Verge Rev discovery and rendering. No third-party Python packages."""
from collections import Counter
import http.client
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import time
from hashlib import sha256

ROOT = Path(__file__).resolve().parent.parent
VERGE = "io.github.clash-verge-rev.clash-verge-rev"
GROUP = "CLAUDE_PROXY_OR_BLOCK"
LISTENER = "claude-pinned-local"
MARK = "// Claude-Protect managed v1 "
BEGIN = "// BEGIN original subscription script\n"
END = "// END original subscription script\n"

# v1.2.0, commit 6e7d47b. The fixture is identical to the published script.
# Fingerprint the protection functions separately from a user's main().
V120_PREFIX = "5937b5d2b16679e1e9b6ebc5f29096d38f0993d2fcec1b34b039690f9afd5e0d"
V120_RULES = "e14de783d61136985739fd5552967a6d74e31720f29db9ac900d352dde5f756e"

# Accept literal names only. A greedy .* would also erase code between two arrays.
JS_STRING = r"""(?:"(?:[^"\\\r\n]|\\[^\r\n])*"|'(?:[^'\\\r\n]|\\[^\r\n])*')"""
NODE_LIST = re.compile(
    rf"^var[ \t]+CLAUDE_NODE_NAMES\s*=\s*\[\s*(?:{JS_STRING}\s*(?:,\s*{JS_STRING}\s*)*,?)?\s*\]\s*;[ \t]*$",
    re.M)
PORT = re.compile(r"^var[ \t]+CLAUDE_PORT\s*=\s*([1-9][0-9]{0,4})\s*;[ \t]*$", re.M)


class SetupError(Exception):
    pass


def require(condition, message):
    if not condition:
        raise SetupError(message)


def json_bytes(value):
    return (json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False) + "\n").encode()


def config_file(path):
    require(not path.is_symlink() and path.is_file(), f"未找到普通配置文件 {path.name}，请检查 Clash 或手动安装。")
    return path.read_bytes()


def yaml_mapping(data):
    # Generated Verge YAML, not arbitrary Ruby objects. Do not echo parser errors
    # because the original line may contain a subscription URL or credentials.
    try:
        return json.loads(data)
    except json.JSONDecodeError:
        pass
    ruby = "/usr/bin/ruby"
    require(Path(ruby).exists(), "解析 Clash 配置需要 macOS 系统 Ruby，请改用手动安装。")
    result = subprocess.run([ruby, "--disable-gems", "-ryaml", "-rjson", "-e",
                             "puts JSON.generate(YAML.safe_load(STDIN.read, permitted_classes: [], aliases: false))"],
                            input=data, capture_output=True, timeout=12,
                            env={"PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"})
    require(result.returncode == 0, "Clash 生成的 YAML 无法安全解析，请检查格式。")
    return json.loads(result.stdout)


def profile_script(base, profiles):
    items = profiles["items"]

    def find(uid):
        matches = [p for p in items if p.get("uid") == uid]
        require(uid and len(matches) == 1, "当前订阅或其扩展脚本不唯一，请在 Clash 中重新激活订阅。")
        return matches[0]

    selected = find(profiles.get("current"))
    uid = (selected.get("option") or {}).get("script")
    script = find(uid)
    name = script.get("file", "")
    require(script.get("type") == "script" and uid != "Script" and name != "Script.js"
            and re.fullmatch(r"[\w.-]+\.js", name) and not (base / "profiles").is_symlink(),
            "只支持独立的订阅级扩展脚本，不能替换全局脚本。")
    require(sum((p.get("option") or {}).get("script") == uid for p in items) == 1
            and sum(p.get("file") == name for p in items) == 1, "扩展脚本被多个订阅共用，请先分开。")
    return base / "profiles" / name


def eligible_nodes(config, proxies):
    nodes = config.get("proxies") or []
    groups = {g["name"] for g in config.get("proxy-groups") or []}
    counts = Counter(n["name"] for n in nodes)
    result = []
    for node in nodes:
        name = node["name"]
        actual = proxies.get(name, {})
        if (not isinstance(name, str) or not name.isprintable() or not name.strip()
                or name.upper() in {"DIRECT", "REJECT", "REJECT-DROP", "COMPATIBLE", "PASS", "GLOBAL", "MATCH"}
                or name.startswith("REPLACE_WITH_") or name in groups or name == GROUP or counts[name] != 1):
            continue
        if (node.get("type", "").lower() == "vless" and actual.get("type") == "Vless"
                and not node.get("dialer-proxy") and not actual.get("dialer-proxy")):
            result.append(name)
    require(result, "找不到同时出现在订阅和内核中的独立 VLESS 节点。不会使用其他协议、嵌套组或代理链。")
    return result


def read_selection(answer, candidates):
    parts = answer.strip().replace("，", ",").split(",")
    require(1 <= len(parts) <= 2 and all(i.strip().isdigit() and 1 <= int(i) <= len(candidates) for i in parts),
            "请输入一个编号，或用逗号分隔同一组主备节点的两个编号。")
    names = [candidates[int(i) - 1] for i in parts]
    if len(names) == 2:
        first, second = [re.fullmatch(r"(.+-\d+)-(主|备)", n) for n in names]
        require(first and second and first[1] == second[1] and first[2] != second[2],
                "仅允许同前缀、同编号的主备节点。也可以仅选择一个节点。")
    return names


def template_for(names, port):
    script = (ROOT / "Claude-Clash/clash-verge.js").read_text()
    require(script.count("var CLAUDE_NODE_NAMES = [];") == 1 and script.count("var CLAUDE_PORT = 17897;") == 1,
            "扩展模板格式已变化，请使用配套安装器。")
    return script.replace("var CLAUDE_PORT = 17897;", f"var CLAUDE_PORT = {port};").replace(
        "var CLAUDE_NODE_NAMES = [];", "var CLAUDE_NODE_NAMES = " + json.dumps(names) + ";")


def original_extension(source):
    """Return the user script and whether the listener belongs to our extension."""
    if source.startswith(MARK):
        header, _, body = source.partition("\n")
        require(header == MARK + sha256(body.encode()).hexdigest() and body.count(BEGIN) == body.count(END) == 1,
                "自动生成的扩展已被手工修改，已停止以免覆盖。")
        return body.split(BEGIN, 1)[1].split(END, 1)[0], True
    # Only normalize the two editable declarations in the shipped header.
    # Keep the original, unnormalized text for unrelated extensions.
    text = source.removeprefix("\ufeff").replace("\r\n", "\n").rstrip() + "\n"
    header, boundary, functions = text.partition("function claudeEligibleNodes(")
    header = NODE_LIST.sub("var CLAUDE_NODE_NAMES = [];", header, count=1)
    header = PORT.sub(lambda m: "var CLAUDE_PORT = 17897;" if int(m[1]) <= 65535 else m[0], header, count=1)
    neutral = header + boundary + functions
    default = template_for([], 17897)
    current = default.split("function main(", 1)[0]
    if neutral.startswith(current):
        old = neutral[len(current):]
    else:
        # Delimit the frozen v1.2.0 implementation, independent of future v2 changes.
        prefix, end, tail = neutral.partition("  config.dns = dns;\n  return config;\n}\n\n")
        old = tail if end and sha256((prefix + end).encode()).hexdigest() == V120_PREFIX else None
    if old is not None:
        if old == default[len(current):]:
            return "", True
        if old.count("return applyClaudeProtection(config);") == 1:
            return old.replace("return applyClaudeProtection(config);", "return config;"), True
    require(not any(tag in source for tag in [MARK, BEGIN, END, GROUP, LISTENER, "applyClaudeProtection"]),
            "现有脚本含未识别的 Claude 保护逻辑，已保留原文件，请手工合并。")
    return source, False


def wrap_extension(original, template):
    old = original if original.strip() else "function main(config) { return config; }\n"
    require(len(re.findall(r"(?m)^\s*function\s+main\s*\(", old)) == 1,
            "订阅脚本需要有一个常规 function main 入口，请先检查。")
    # A separate lexical scope prevents existing functions and var declarations
    # from shadowing the protection template. Keep its main() and return value.
    call = "return applyClaudeProtection(config);"
    require(template.count(call) == 1, "扩展模板入口已变化，未替换原脚本。")
    wrapped = template.replace(call, "return applyClaudeProtection(claudeProtectOriginal(config, profileName));")
    body = ("var claudeProtectOriginal = (function () {\n" + BEGIN + old.rstrip("\n") + "\n" + END
            + "return main;\n})();\n" + wrapped)
    return MARK + sha256(body.encode()).hexdigest() + "\n" + body


def render(config, source, names, port):
    original, known = original_extension(source)
    groups = [g for g in config.get("proxy-groups", []) if g.get("name") == GROUP]
    listeners = [l for l in config.get("listeners", []) if l.get("name") == LISTENER]
    require(not (groups or listeners) or (known and len(groups) == len(listeners) == 1
            and groups[0].get("type") == "select" and groups[0].get("disable-udp") is True
            and listeners[0].get("type") == "mixed" and listeners[0].get("udp") is False
            and listeners[0].get("proxy") == GROUP
            and listeners[0].get("listen") == "127.0.0.1" and listeners[0].get("port") == port),
            "检测到未知同名策略组、监听器或端口变化，请核对原有配置。")
    # The running config already contains the old script's 30 prepended rules.
    # Remove only that exact block, including the retired Code path regex.
    # The caller retains the original bytes for rollback.
    rules = config.get("rules") or []
    if known and len(rules) >= 30 and sha256("\n".join(rules[:30]).encode()).hexdigest() == V120_RULES:
        config = {**config, "rules": rules[30:]}
    template = template_for(names, port)
    script = wrap_extension(original, template)
    data = {"script": script, "template": template, "config": json.dumps(config, allow_nan=False)}
    output = subprocess.run(["/usr/bin/xcrun", "swift", str(ROOT / "lib/render-setup.swift")],
                            input=json_bytes(data), capture_output=True, timeout=120)
    require(output.returncode == 0, "生成配置失败，请检查扩展语法、端口冲突及 Swift 工具链。")
    candidate = json.loads(output.stdout)
    require(candidate["proxy-groups"][0]["proxies"] == ["REJECT"] + names, "候选组与已确认的节点不符。")
    # The template may change only these top-level keys. This also catches data
    # loss if JavaScript cannot represent a number from the original subscription.
    changed = {key for key in config.keys() | candidate.keys() if config.get(key) != candidate.get(key)}
    require(changed <= {"proxy-groups", "listeners", "rules", "mode", "find-process-mode", "dns"}
            and candidate["proxy-groups"][1:] == [g for g in config.get("proxy-groups", []) if g.get("name") != GROUP]
            and candidate["listeners"][:-1] == [l for l in config.get("listeners", []) if l.get("name") != LISTENER],
            "生成配置意外改变了其他订阅字段，已中止。")
    return script.encode(), candidate


def control_socket():
    temporary = subprocess.check_output(["/usr/bin/getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()
    for folder in [f"/var/run/clash-verge-service/users/{os.getuid()}", temporary, "/tmp/verge"]:
        path = Path(folder) / "verge-mihomo.sock"
        if path.is_socket() and not path.is_symlink() and path.stat().st_uid in (0, os.getuid()):
            return path
    raise SetupError("未找到 Clash Verge 的本地套接字，请先启动 Clash Verge Rev。")


class Controller:
    """Strictly local, no HTTP proxy, redirects, bearer token or shell expansion."""
    def __init__(self, path):
        self.path = path
        self.pid = None

    def connect(self):
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            sock.settimeout(15)
            sock.connect(str(self.path))
            pid = sock.getsockopt(0, 2)  # Darwin SOL_LOCAL, LOCAL_PEERPID
            if self.pid is None:
                executable = subprocess.check_output(["/bin/ps", "-p", str(pid), "-o", "comm="], text=True).strip()
                require(Path(executable).name in ("verge-mihomo", "verge-mihomo-alpha")
                        and executable.startswith(("/Applications/Clash Verge.app/Contents/MacOS/",
                                                   "/Library/Application Support/clash-verge-service/cores/",
                                                   str(Path.home() / "Applications/Clash Verge.app/Contents/MacOS/"))),
                        "本地接口不属于 Clash Verge 内核。")
                self.pid = pid
            require(self.pid == pid, "Clash 内核在安装过程中已切换。")
            return sock
        except BaseException:
            sock.close()
            raise

    def request(self, path, data=None):
        conn = http.client.HTTPConnection("localhost", timeout=15)
        try:
            conn.sock = self.connect()
            body = json_bytes(data) if data is not None else None
            conn.request("PUT" if body else "GET", path, body, {"Content-Type": "application/json", "Connection": "close"})
            response = conn.getresponse()
            require(response.status in ((200, 204) if body else (200,)), f"Mihomo 接口请求失败（HTTP {response.status}）。")
            payload = response.read()
            return json.loads(payload) if payload else {}
        finally:
            conn.close()

    def reload(self, payload):
        self.request("/configs?force=true", {"payload": payload.decode()})

    def select(self, node):
        self.request("/proxies/" + GROUP, {"name": node})

    def proxies(self):
        return self.request("/proxies")["proxies"]

    def verify(self, node, names, mixed):
        for _ in range(15):
            active = self.request("/configs")
            group = self.proxies().get(GROUP, {})
            if (active.get("mode", "").lower() == "rule" and active.get("mixed-port") == mixed
                    and active.get("find-process-mode") == "always" and active.get("tun", {}).get("enable")
                    and active["tun"].get("auto-route") and group.get("now") == node
                    and group.get("all") == ["REJECT"] + names):
                return
            time.sleep(0.2)
        raise SetupError("重载后代理组、规则模式、端口或 TUN 状态与预期不符。")
