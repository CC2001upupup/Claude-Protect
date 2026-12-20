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
    require(len(pids) == 1, "Could not verify which process listens on the AdsPower local API port.")
    command = subprocess.check_output(["/bin/ps", "-p", pids.pop(), "-o", "comm="], text=True).strip()
    require(any(command.startswith(str(path / "AdsPower Global.app/Contents") + "/")
                for path in (Path("/Applications"), Path.home() / "Applications")),
            "The local API port does not belong to AdsPower Global.")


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
            require(response.status == 200, "The AdsPower API request failed. Check access and the local API port.")
            value = json.loads(response.read())
            require(value.get("code") == 0, "AdsPower rejected the request. Check the API key, permissions and version.")
            return value.get("data")
        finally:
            conn.close()


def profile(api, uid):
    rows = api.request("list", {"profile_id": [uid], "limit": 2})["list"]
    require(len(rows) == 1 and rows[0].get("profile_id") == uid, "Could not match the AdsPower profile ID to exactly one profile.")
    return rows[0]


def matches(row, port):
    proxy = row.get("user_proxy_config") or {}
    return (proxy.get("proxy_soft") == "other" and proxy.get("proxy_type", "").lower() == "socks5"
            and proxy.get("proxy_host") == "127.0.0.1" and str(proxy.get("proxy_port")) == str(port)
            and not any(proxy.get(k) for k in ["proxy_user", "proxy_password", "proxy_url"])
            and str(proxy.get("global_config", "0")) == "0")


def configure(api, uid, port, backup, ask=input):
    require(re.fullmatch(r"[A-Za-z0-9_-]{1,96}", uid), "Enter a single profile ID. Names and combined IDs are not supported.")
    row = profile(api, uid)
    if matches(row, port):
        print("The AdsPower profile already uses this proxy. No changes were needed.")
        return
    require((row.get("user_proxy_config") or {}).get("proxy_soft") == "no_proxy"
            and str(row.get("fbcc_proxy_acc_id") or "0") == "0",
            "This profile already has a custom or shared proxy. It was left unchanged. Check it in AdsPower.")
    name = "".join(c for c in str(row.get("name", "")) if c.isprintable())
    print(f"Only AdsPower profile '{name}' ({uid}) will change from No Proxy to SOCKS5 127.0.0.1:{port}.")
    require(ask("Change this profile? [y/N] ").strip().lower() == "y", "Skipped the AdsPower change.")
    again = profile(api, uid)
    require(all(again.get(k) == row.get(k) for k in ["name", "user_proxy_config", "fbcc_proxy_acc_id"]),
            "The profile changed during confirmation. Nothing was written.")
    state = api.request("active?profile_id=" + uid)
    require(state.get("status") == "Inactive", "Close this profile in AdsPower and run the separate AdsPower setup again.")
    # Retain only the reversible no_proxy state. API responses may include login fields.
    with (backup / "adspower-before.json").open("xb") as f:
        f.write(json_bytes({"profile_id": uid, "user_proxy_config": {"proxy_soft": "no_proxy"}}))
    api.request("update", {"profile_id": uid, "user_proxy_config": {
        "proxy_soft": "other", "proxy_type": "socks5", "proxy_host": "127.0.0.1",
        "proxy_port": str(port), "proxy_user": "", "proxy_password": "", "global_config": "0"}})
    require(matches(profile(api, uid), port), "Could not verify the saved proxy settings. Check them in AdsPower immediately.")
    print("Confirmed the saved SOCKS5 host and port for this profile.")


def instructions(port):
    print(f"\nRequired for AdsPower users — set this profile to SOCKS5 127.0.0.1:{port} instead of No Proxy.")
    print("Click Check Proxy to verify the exit IP and region, then check the start page and the connection chain in Clash.")
    print("The installer has not verified the public exit IP. See AdsPower in the README for all required steps.")


def run(uid, api_port, port, backup):
    try:
        require(sys.stdin.isatty(), "Enter the API key in an interactive terminal.")
        verify_server(api_port)
        key = getpass.getpass("AdsPower API key (hidden, leave blank if authentication is disabled) ").strip()
        configure(LocalAPI(api_port, key), uid, port, backup)
        return 0
    except SetupError as error:
        print(error, file=sys.stderr)
    except (OSError, subprocess.SubprocessError, http.client.HTTPException, ValueError,
            KeyError, TypeError, AttributeError, EOFError, KeyboardInterrupt):
        print("The AdsPower request was interrupted or returned an unexpected response. Check the final settings manually.", file=sys.stderr)
    finally:
        instructions(port)
    return 2
