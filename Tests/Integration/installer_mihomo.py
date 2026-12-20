"""Confirm the installer's controller operations on a disposable, loopback-only core."""
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "lib"))
from setup_clash import Controller, GROUP, json_bytes, render


def run(work, program):
    control = work / "isolated.sock"
    with socket.socket() as mixed, socket.socket() as listener, socket.socket() as sink:
        for s in [mixed, listener, sink]:
            s.bind(("127.0.0.1", 0))
        mixed_port, port, target = [s.getsockname()[1] for s in (mixed, listener, sink)]
    names = ["Test-01-primary", "Test-01-backup"]
    original = {"mixed-port": mixed_port, "mode": "rule", "ipv6": False, "allow-lan": False,
                "external-controller-unix": str(control), "tun": {"enable": False}, "dns": {"enable": False},
                "proxies": [{"name": name, "type": "vless", "server": "127.0.0.1", "port": target,
                             "uuid": "4f2a5010-8f8a-4e29-8dc1-f9644eff138d"} for name in names],
                "profile": {"store-selected": True}, "rules": ["MATCH,DIRECT"]}
    _, candidate = render(original, "", names, port)
    candidate["dns"] = {"enable": False}
    config = work / "config.yaml"
    config.write_bytes(json_bytes(original))
    process = subprocess.Popen([program, "-d", str(work), "-f", str(config)], stdout=subprocess.DEVNULL)
    try:
        api = Controller(control)
        # Require the pid of this child instead of locating any system service.
        api.pid = process.pid
        # The socket appears before the initial profile has finished loading.
        for _ in range(150):
            assert process.poll() is None
            if control.is_socket() and api.request("/configs")["mixed-port"] == mixed_port:
                break
            time.sleep(0.03)
        else:
            raise AssertionError("isolated core never loaded the initial mixed port")
        assert GROUP not in api.proxies()
        api.reload(json_bytes(candidate))
        start = api.proxies()[GROUP]
        assert start["now"] == "REJECT" and start["all"] == ["REJECT"] + names
        api.select(names[0])
        assert api.proxies()[GROUP]["now"] == names[0]
        assert api.request("/configs")["find-process-mode"] == "always"
        assert api.request("/rules")["rules"][0]["proxy"] == GROUP
        with socket.create_connection(("127.0.0.1", port), timeout=1) as test:
            test.sendall(b"\x05\x01\x00")
            assert test.recv(2) == b"\x05\x00"
        api.reload(json_bytes(original))
        assert GROUP not in api.proxies()
        assert api.request("/rules")["rules"][0]["proxy"] == "DIRECT"
        assert api.request("/configs")["mixed-port"] == mixed_port
        print("PASS isolated setup: payload reload, REJECT default, VLESS selector, SOCKS5 and restore")
    finally:
        process.terminate()
        process.wait(timeout=5)


if __name__ == "__main__":
    executable = sys.argv[1] if len(sys.argv) == 2 else "/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo"
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="installer-core-") as temp:
        run(Path(temp), executable)
