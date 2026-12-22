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
    require(not path.is_symlink(), f"Refusing to use the symlinked directory {path.name}.")
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    require(path.is_dir() and path.stat().st_uid == os.getuid(), f"The current user does not own the directory {path.name}.")
    return path


def backup_directory(support):
    root = directory(support / "ClaudeProtectBackups")
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S-")
    return Path(tempfile.mkdtemp(prefix=stamp, dir=root))


def atomic_write(path, data, mode):
    directory(path.parent)
    require(not path.is_symlink(), f"Refusing to write through the symbolic link {path.name}.")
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
        require(not path.is_symlink(), f"The configuration file {path.name} cannot be a symbolic link.")
        if optional and not path.exists():
            self.before[path] = (None, 0o600)
        else:
            self.before[path] = (config_file(path), stat.S_IMODE(path.stat().st_mode))
        return self.before[path][0]

    def unchanged(self, paths=None):
        for path in paths or self.before:
            data = self.before[path][0]
            require(not path.is_symlink() and (not path.exists() if data is None else config_file(path) == data),
                    f"{path.name} changed during setup. Run the installer again.")

    def backup(self, dest):
        manifest = {}
        for path, (data, mode) in self.before.items():
            rel = path.relative_to(self.home)
            manifest[str(rel)] = None
            if data is not None:
                saved = dest / rel
                atomic_write(saved, data, 0o600)
                require(saved.read_bytes() == data, "Backup verification failed.")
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
                require(current == updated, "Another program changed the configuration.")
                if prior is None:
                    path.unlink()
                else:
                    atomic_write(path, prior, mode)
            except (OSError, SetupError):
                failed.append(path.name)
        return failed


def update_fields(existing, template):
    require(isinstance(existing, dict), "An existing field is not a JSON object. Check the configuration manually.")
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
            "A custom Guard policy or node protocol was detected. Use the manual upgrade path to preserve it.")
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
    require(program.is_file(), "Could not find the stable Mihomo bundled with Clash Verge. Cannot validate the configuration.")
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
    require(result.returncode == 0, "Mihomo could not validate the isolated configuration. Use manual setup if your profile references external files.")


def build_guard(work):
    print("Building Guard and running self-tests. Clash is unchanged so far.", flush=True)
    script = 'set -euo pipefail; source "$1/lib/common.zsh"; guard_build "$1" "$2/claude-proxy-guard"'
    subprocess.run(["/bin/zsh", "-f", "-c", script, "build-guard", str(ROOT), str(work)], check=True)


def snapshot(binary, settings):
    return json.loads(subprocess.check_output([str(binary), "--config", str(settings), "--status"],
                                              stderr=subprocess.DEVNULL, timeout=15))


def confirm_idle(work, core):
    # In particular, do not enable enforcement or change routes under a running Claude Code task.
    report = snapshot(work / "claude-proxy-guard", work / "observe.json")
    require(report["corePeerPID"] == core.pid and report["clashRunning"] and report["tun"],
            "Guard could not verify Clash, the core or TUN. Check your system settings.")
    require(not report["claudeRunning"] and not report["claudeCLIProcesses"] and not report["browsersUsingClaude"],
            "Save your work, close Claude Desktop, Claude Code and any Claude tabs, then try again.")
    domains = report["protectedDomains"]
    for item in core.request("/connections").get("connections") or []:
        meta = item["metadata"]
        hosts = [str(meta.get(k, "")).lower().rstrip(".") for k in ("host", "sniffHost")]
        require(not any(host == d or host.endswith("." + d) for host in hosts for d in domains),
                "The core still has open Claude connections. Close the applications using them first.")


def install_guard(work, upgrade):
    command = ["/bin/zsh", "-f", str(ROOT / "Install.command"), f"--setup-dir={work}"]
    if upgrade:
        command.extend(["--upgrade", "--reset-settings"])
    subprocess.run(command, check=True)


class Installation:
    def __init__(self, home, core, port=None, skip_code=False, adopt_legacy=False):
        self.support = home / "Library/Application Support"
        self.base = self.support / VERGE
        self.guard = self.support / "ClaudeProxyGuard"
        self.core = core
        self.changes = Changes(home)
        watch = self.changes.watch
        require(not self.base.is_symlink() and not self.guard.is_symlink(), "The application data directory cannot be a symbolic link.")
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
                "The existing Guard installation is incomplete. Check its directory and login item.")
        if self.upgrade:
            watch(self.guard / "claude-proxy-guard")
            watch(self.guard / "VERSION")
            watch(self.guard / "ClaudeProxyGuard.swift", optional=True)
            watch(self.guard / "settings.json.bak", optional=True)
        elif (ROOT / "settings.json").exists():
            self.previous = config_file(ROOT / "settings.json")
        settings = json.loads(self.previous or b"{}")
        pin = settings.get("pinnedProxy", {})
        self.legacy_pin = None
        if adopt_legacy:
            require(self.upgrade and config_file(self.guard / "VERSION").strip() == b"Claude TUN Guard 1.2.2",
                    "Legacy adoption is only for an installed Claude TUN Guard 1.2.2.")
            original = watch(self.base / "profiles" / "Script.js").decode()
            require(all(key in original for key in ("CLAUDE_PINNED_NODES", "CLAUDE_GUARD_GROUP", GROUP, LISTENER)),
                    "Unrecognized global extension. Use manual migration.")
            self.legacy_pin = pin
        self.port = port if port is not None else pin.get("port", 17897)
        require(type(self.port) is int and 1 <= self.port <= 65535 and self.port != self.mixed,
                "The dedicated port is unavailable or conflicts with the mixed port.")
        self.mode = settings.get("action", {}).get("mode", "enforce")
        self.proxies = self.check_state()
        self.candidates = eligible_nodes(self.config, self.proxies)
        self.old_selection = self.proxies.get(GROUP, {}).get("now")
        self.code_path = None
        if not skip_code and (os.environ.get("CLAUDE_CONFIG_DIR") or (home / ".claude").is_dir()
                              or (home / ".local/bin/claude").is_file() or shutil.which("claude")):
            code_dir = Path(os.environ.get("CLAUDE_CONFIG_DIR") or home / ".claude").expanduser()
            require(code_dir.is_absolute() and home in code_dir.resolve().parents and not code_dir.is_symlink()
                    and code_dir.resolve() == code_dir, "The Claude Code settings directory is outside your home directory or contains symlinks. Configure it manually.")
            self.code_path = code_dir / "settings.json"
            require(self.code_path not in self.changes.before and self.code_path != ROOT / "settings.json",
                    "The Claude Code directory conflicts with the Guard settings.")
            self.code_data = code_settings(watch(self.code_path, optional=True), self.port)

    def check_state(self):
        live = self.core.request("/configs")
        require(live.get("mode", "").lower() == "rule" and self.config.get("mode", "").lower() == "rule"
                and live.get("mixed-port") == self.mixed and live.get("ipv6") == self.config.get("ipv6", False),
                "Select Rule mode in Clash Verge and activate the profile first.")
        require(all(c.get("tun", {}).get("enable") and c["tun"].get("auto-route")
                    for c in (live, self.config)), "Enable TUN and auto-route in Clash Verge first.")
        require(self.config.get("profile", {}).get("store-selected") is not False,
                "The profile does not save node selections. Enable store-selected first.")
        proxies = self.core.proxies()
        require((GROUP in proxies) == any(g.get("name") == GROUP for g in self.config.get("proxy-groups", [])),
                "The active dedicated group differs from the runtime file. Reactivate the profile in Clash.")
        return proxies

    def choose(self, ask=input):
        print("These standalone VLESS nodes have matching names in the profile and running core. Choose only nodes you trust.")
        for i, name in enumerate(self.candidates, 1):
            status = " (current dedicated node)" if self.old_selection == name else ""
            if self.proxies[name].get("alive") is False:
                status += " (reported offline)"
            print(f"  {i}. {name}{status}")
        if self.old_selection == "REJECT":
            print("The dedicated group is set to REJECT. It will change only after you choose and confirm a node.")
        answer = ask("Enter the preferred node number and optionally a comma and its backup number (press Return to quit) ")
        require(answer.strip(), "Canceled.")
        self.names = read_selection(answer, self.candidates)
        require(self.proxies[self.names[0]].get("alive") is not False, "The preferred node is reported offline. Nothing was changed.")

    def prepare(self, work):
        if not any(l.get("name") == LISTENER and l.get("port") == self.port for l in self.config.get("listeners", [])):
            require(free_port(self.port), "The dedicated port is in use. Specify a free port with --auto --port PORT.")
        if self.legacy_pin is not None:
            require(set(self.names) <= set(self.legacy_pin["allowedNodes"]),
                    "Legacy migration only accepts already approved nodes.")
        self.extension, candidate = render(self.config, self.source, self.names, self.port, self.legacy_pin)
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
                and set(self.names) <= set(eligible_nodes(self.config, current)), "The nodes or group selection changed. Review and confirm your choice again.")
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
                    "Clash overwrote the proposed configuration during reload. Setup cannot safely continue.")
            if self.code_path:
                changes.write(self.code_path, self.code_data)
            (install or install_guard)(work, self.upgrade)
        except BaseException:
            failed = changes.restore()
            if touched:
                try:
                    require(self.runtime.name not in failed and self.script.name not in failed, "The file changed.")
                    if self.reload:
                        self.core.reload(self.raw)
                    if self.old_selection:
                        self.core.select(self.old_selection)
                    require(self.core.proxies().get(GROUP, {}).get("now") == self.old_selection,
                            "Could not verify the restored dedicated group.")
                except (SetupError, OSError, ValueError, KeyError, http.client.HTTPException):
                    failed.append("Mihomo")
            if failed:
                print("Could not verify all rollback steps. Keep Claude closed and check the backups for " + ", ".join(failed), file=sys.stderr)
            else:
                print("Rolled back the changes to Clash and Claude Code settings.", file=sys.stderr)
            raise


def arguments(argv):
    parser = argparse.ArgumentParser(prog="./Install.command", description="Configure the active Clash Verge profile and install or upgrade Claude-Guard.",
                                     epilog="Manual Guard options include --guard-only, --check and --upgrade [--check] [--reset-settings].")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--auto", action="store_true", help="Run interactive setup (the default when opened from Finder)")
    mode.add_argument("--plan", action="store_true", help="Preview and validate without reloading Clash, installing Guard or contacting AdsPower")
    mode.add_argument("--adspower", metavar="ID", help="Configure just this AdsPower profile using the installed proxy")
    parser.add_argument("--port", type=int, help="Set the dedicated port on first install (default 17897)")
    parser.add_argument("--skip-code", action="store_true", help="Leave Claude Code settings unchanged")
    parser.add_argument("--adopt-legacy", action="store_true",
                        help="Migrate the 1.2.2 global pin through the active profile, preserving the global script")
    parser.add_argument("--ads-id", help="Set up this AdsPower profile ID after installation")
    parser.add_argument("--ads-port", type=int, default=50325, help="Set the AdsPower local API port (default 50325)")
    args = parser.parse_args(argv)
    if args.adspower is not None and (not args.adspower or args.ads_id or args.skip_code or args.adopt_legacy or args.port is not None):
        parser.error("--adspower ID can only be combined with --ads-port")
    if args.plan and args.ads_id:
        parser.error("--plan does not contact AdsPower. Remove --ads-id")
    if not 1 <= args.ads_port <= 65535:
        parser.error("The AdsPower API port must be between 1 and 65535")
    return args


def summary(plan):
    print(f"Keep mixed port {plan.mixed} and use 127.0.0.1:{plan.port} for the dedicated listener.")
    print(f"Use profile script {plan.script.name}. Guard will be {'upgraded' if plan.upgrade else 'installed'} in {plan.mode} mode.")
    if plan.code_path:
        print(f"Merge proxy and sandbox settings into {plan.code_path}. This replaces proxy variables, sandbox ports and the command exception list. Other fields are preserved.")
    else:
        print("Leave Claude Code user settings unchanged.")
    print("The experimental firewall and system-wide IPv6 settings will remain unchanged.")


def main(argv):
    args = arguments(argv)
    require(sys.platform == "darwin" and os.geteuid() != 0, "Run as the logged-in macOS user without sudo.")
    os.umask(0o077)
    home = Path.home()
    support = home / "Library/Application Support"
    core = Controller(control_socket())
    with tempfile.TemporaryDirectory(prefix="claude-protect-", dir="/tmp") as folder:
        work = Path(folder)
        if args.adspower:
            guard = support / "ClaudeProxyGuard"
            require(not guard.is_symlink(), "Could not verify the Guard installation directory.")
            settings = json.loads(config_file(guard / "settings.json"))
            settings["connectivity"] = {"enabled": False}
            settings["socketPath"] = str(core.path)
            (work / "observe.json").write_bytes(json_bytes(settings))
            core.request("/configs")
            report = snapshot(guard / "claude-proxy-guard", work / "observe.json")
            require(report["corePeerPID"] == core.pid and report["pinnedGroup"] == GROUP
                    and report["decision"] in ("protected", "configured-awaiting-connection")
                    and report["pinnedPortStatus"]["ownedByCore"] and not report.get("warning")
                    and not report.get("offlineReason"), "The dedicated listener failed the Guard check. Fix the Clash configuration first.")
            dest = backup_directory(support)
            print(f"Backup directory for this operation is {dest}")
            return setup_ads.run(args.adspower, args.ads_port, report["pinnedPort"], dest)

        plan = Installation(home, core, args.port, args.skip_code, args.adopt_legacy)
        if plan.legacy_pin is not None:
            allowed = plan.legacy_pin["allowedNodes"]
            plan.candidates = [n for n in allowed if n in plan.candidates]
            require(plan.candidates, "No previously trusted VLESS node is available for this migration.")
            print("The existing global script will be preserved. Only the active profile will receive the overlay.")
        summary(plan)
        if args.plan:
            print(f"Found {len(plan.candidates)} eligible nodes. The first is used only to validate the template. The active selection will stay unchanged.")
            plan.names = plan.candidates[:1]
            plan.prepare(work)
            print("Configuration validated. No settings were written, Clash was not reloaded and Guard was not installed.")
            setup_ads.instructions(plan.port)
            return 0

        plan.choose()
        uid = args.ads_id
        if uid is None and any((d / "AdsPower Global.app").exists() for d in (Path("/Applications"), home / "Applications")):
            uid = input("AdsPower profile ID (press Return to configure it manually later) ").strip()
        plan.prepare(work)
        print("Preferred node is " + plan.names[0])
        if len(plan.names) == 2:
            print("Backup node is " + plan.names[1] + ". Switch manually when needed. There is no automatic failover.")
        print("Setup backs up your settings and reloads Clash if needed. This may briefly interrupt connectivity. Save your work and close Claude and related tabs.")
        if plan.mode == "enforce":
            print("In enforce mode, Guard can quit enabled targets. Browser actions are limited to warnings.")
            if json.loads(plan.settings).get("reopenAfterProtection"):
                print("After a Guard shutdown, Desktop can reopen automatically. Check interrupted tasks manually.")
        require(input("Proceed with this plan? [y/N] ").strip().lower() == "y", "Canceled. No configuration changes were written.")
        build_guard(work)
        subprocess.run([str(work / "claude-proxy-guard"), "--config", str(work / "settings.json"),
                        "--validate-config"], check=True)
        confirm_idle(work, core)
        dest = backup_directory(support)
        print(f"Backups saved in {dest}", flush=True)
        # Serialize setup runs for this subscription. Recheck file contents after taking the lock.
        with plan.profiles.open("rb") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise SetupError("Another installer is changing this profile.")
            plan.apply(work, dest)
        print(f"Guard is installed and passed its setup checks. The dedicated proxy is 127.0.0.1:{plan.port}.")
        if plan.code_path:
            print("If a shell startup script resets the proxy, check the Claude Code subprocess environment as described in Claude-Clash/README.md.")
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
        print(f"Setup stopped. {exc}", file=sys.stderr)
    except (KeyboardInterrupt, EOFError):
        print("Canceled.", file=sys.stderr)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, http.client.HTTPException, subprocess.SubprocessError) as exc:
        print(f"Setup did not finish ({type(exc).__name__}). Check the profile format, local API, build tools and messages above.", file=sys.stderr)
    sys.exit(1)
