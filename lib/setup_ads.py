"""Optional single-profile AdsPower setup. No browser launch or remote IP probe."""
import getpass
import http.client
import json
from pathlib import Path
import re
import subprocess
import sys
import time

from setup_clash import SetupError, json_bytes, require

API = "/api/v2/browser-profile/"


def verify_server(port):
    # Never send the API key to an arbitrary service that happens to use 50325.
    result = subprocess.run(["/usr/sbin/lsof", "-nP", "-a", f"-iTCP:{port}", "-sTCP:LISTEN", "-Fp"],
                            capture_output=True, text=True, timeout=5)
    pids = set(re.findall(r"^p(\d+)$", result.stdout, re.M))
    require(len(pids) == 1, "无法确认 AdsPower 本地 API 的监听进程。")
    command = subprocess.check_output(["/bin/ps", "-p", pids.pop(), "-o", "comm="], text=True).strip()
    require(any(command.startswith(str(path / "AdsPower Global.app/Contents") + "/")
                for path in (Path("/Applications"), Path.home() / "Applications")),
            "本地 API 端口不属于 AdsPower Global。")


class LocalAPI:
    def __init__(self, port, key):
        self.port = port
        self.key = key
        self.next_call = 0.0

    def request(self, endpoint, data=None):
        time.sleep(max(0, self.next_call - time.monotonic()))
        verify_server(self.port)
        self.next_call = time.monotonic() + 1.1
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        try:
            headers = {"Content-Type": "application/json", "Connection": "close"}
            if self.key:
                headers["Authorization"] = "Bearer " + self.key
            conn.request("POST" if data is not None else "GET", API + endpoint,
                         json_bytes(data) if data is not None else None, headers)
            response = conn.getresponse()
            require(response.status == 200, "AdsPower API 请求失败，请检查授权和端口。")
            value = json.loads(response.read())
            require(value.get("code") == 0, "AdsPower API 拒绝了请求，请核对 API Key、权限和版本。")
            return value.get("data")
        finally:
            conn.close()


def profile(api, uid):
    rows = api.request("list", {"profile_id": [uid], "limit": 2})["list"]
    require(len(rows) == 1 and rows[0].get("profile_id") == uid, "未能唯一匹配指定的 AdsPower 环境 ID。")
    return rows[0]


def matches(row, port):
    proxy = row.get("user_proxy_config") or {}
    return (proxy.get("proxy_soft") == "other" and proxy.get("proxy_type", "").lower() == "socks5"
            and proxy.get("proxy_host") == "127.0.0.1" and str(proxy.get("proxy_port")) == str(port)
            and not any(proxy.get(k) for k in ["proxy_user", "proxy_password", "proxy_url"])
            and str(proxy.get("global_config", "0")) == "0")


def configure(api, uid, port, backup, ask=input):
    require(re.fullmatch(r"[A-Za-z0-9_-]{1,96}", uid), "请填写环境 ID，不能使用名称或组合编号。")
    row = profile(api, uid)
    if matches(row, port):
        print("AdsPower 的环境代理已匹配，无需修改。")
        return
    require((row.get("user_proxy_config") or {}).get("proxy_soft") == "no_proxy"
            and str(row.get("fbcc_proxy_acc_id") or "0") == "0",
            "已有自定义或共享代理，未覆盖。请在 AdsPower 中手动核对。")
    name = "".join(c for c in str(row.get("name", "")) if c.isprintable())
    print(f"仅将 AdsPower 环境「{name}」({uid}) 从本地直连改为 SOCKS5 127.0.0.1:{port}。")
    require(ask("确认修改此环境？[y/N] ").strip().lower() == "y", "已跳过更改 AdsPower。")
    again = profile(api, uid)
    require(all(again.get(k) == row.get(k) for k in ["name", "user_proxy_config", "fbcc_proxy_acc_id"]),
            "环境在确认期间发生了变化，未写入。")
    state = api.request("active?profile_id=" + uid)
    require(state.get("status") == "Inactive", "请先正常关闭该环境，再单独执行 AdsPower 配置。")
    # Retain only the reversible no_proxy state. API responses may include login fields.
    with (backup / "adspower-before.json").open("xb") as f:
        f.write(json_bytes({"profile_id": uid, "user_proxy_config": {"proxy_soft": "no_proxy"}}))
    api.request("update", {"profile_id": uid, "user_proxy_config": {
        "proxy_soft": "other", "proxy_type": "socks5", "proxy_host": "127.0.0.1",
        "proxy_port": str(port), "proxy_user": "", "proxy_password": "", "global_config": "0"}})
    require(matches(profile(api, uid), port), "未能回读确认代理设置，请立即在 AdsPower 中核对。")
    print("已回读确认指定环境的 SOCKS5 地址和端口。")


def instructions(port):
    print(f"\n【使用 AdsPower 必做】目标环境须使用 SOCKS5 127.0.0.1:{port}，不能保留「本地直连」。")
    print("必须点击「检查代理」核对出口 IP 和地区，再核对启动页及 Clash 的连接链。")
    print("当前没有验证此环境的公网出口。完整步骤见 README 的 AdsPower 小节。")


def run(uid, api_port, port, backup):
    try:
        require(sys.stdin.isatty(), "需要在终端交互输入 API Key。")
        verify_server(api_port)
        key = getpass.getpass("AdsPower API Key（隐藏输入，未启用鉴权可留空） ").strip()
        configure(LocalAPI(api_port, key), uid, port, backup)
        return 0
    except SetupError as error:
        print(error, file=sys.stderr)
    except (OSError, subprocess.SubprocessError, http.client.HTTPException, ValueError,
            KeyError, TypeError, AttributeError, EOFError, KeyboardInterrupt):
        print("AdsPower 请求中断或响应不兼容，无法确认最终配置。请手动检查。", file=sys.stderr)
    finally:
        instructions(port)
    return 2
