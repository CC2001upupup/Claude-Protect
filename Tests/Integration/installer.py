"""Test the installer in a synthetic home. Never load a host profile or LaunchAgent."""
import contextlib
import io
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "lib"))
import auto_install as install
import setup_ads as ads
import setup_clash as clash
from setup_clash import GROUP, SetupError, json_bytes

NODES = ["Test-01-主", "Test-01-备"]
EXTENSION = """var local = "kept";
function main(config, profileName) {
  config.custom = local + profileName;
  return config;
}
"""
V120 = (Path(__file__).parent / "fixtures/clash-verge-v1.2.0.js").read_text()


def run_fixture(source, config):
    # Only execute the committed release fixture or locally generated test cases.
    script = source + "\nconsole.log(JSON.stringify(main(" + json.dumps(config) + ",'123')));"
    return json.loads(subprocess.check_output(["node", "-"], input=script, text=True))


def base_config():
    return {"mode": "rule", "mixed-port": 7890, "ipv6": False,
            "tun": {"enable": True, "auto-route": True}, "profile": {"store-selected": True},
            "rules": ["DOMAIN-SUFFIX,campus.example,DIRECT", "MATCH,General"],
            "proxies": [{"name": name, "type": "vless"} for name in NODES],
            "proxy-groups": [{"name": "General", "type": "select", "proxies": ["DIRECT"]}],
            "dns": {"nameserver-policy": {"+.campus.example": ["dhcp://en0"]}}}


class MockCore:
    pid = 321

    def __init__(self, home):
        self.path = home / "mock.sock"
        self.config = base_config()
        self.calls = []
        self.current = None

    def request(self, path):
        if path == "/connections":
            return {"connections": []}
        assert path == "/configs"
        return self.config

    def proxies(self):
        table = {n: {"type": "Vless", "alive": True} for n in NODES}
        if self.current:
            table[GROUP] = {"now": self.current, "all": self.config["proxy-groups"][0]["proxies"]}
        return table

    def reload(self, payload):
        self.calls.append("reload")
        self.config = json.loads(payload)
        self.current = "REJECT" if self.config["proxy-groups"][0]["name"] == GROUP else None

    def select(self, name):
        self.calls.append("select")
        self.current = name

    verify = clash.Controller.verify


class InstallerTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir="/tmp", prefix="claude-setup-test-")
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve()
        self.work = self.home / "work"
        self.work.mkdir()
        self.support = self.home / "Library/Application Support"
        self.base = self.support / clash.VERGE
        self.script = self.base / "profiles" / "test.js"
        self.script.parent.mkdir(parents=True)
        self.script.write_text(EXTENSION)
        self.runtime = self.base / "clash-verge.yaml"
        self.runtime.write_bytes(json_bytes(base_config()))
        self.profiles = self.base / "profiles.yaml"
        self.profiles.write_text("""current: local
items:
  - uid: local
    option: {script: foo}
  - {uid: foo, type: script, file: test.js}
""")
        self.code = self.home / ".claude/settings.json"
        self.code.parent.mkdir()
        self.code.write_text('{"model":"existing","env":{"OTHER":"kept"},"sandbox":{"network":{"allowUnixSockets":["foo"]}}}')
        # The real checkout can contain private settings.json. Only templates are copied.
        shutil.copyfile(ROOT / "settings.example.json", self.home / "settings.example.json")
        (self.home / "Claude-Clash").mkdir()
        shutil.copyfile(ROOT / "Claude-Clash/claude-code.settings.example.json",
                        self.home / "Claude-Clash/claude-code.settings.example.json")
        for mock in (patch.object(install, "ROOT", self.home), patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": ""}),
                     patch.object(install, "validate_core"), patch.object(install, "free_port", return_value=True)):
            mock.start()
            self.addCleanup(mock.stop)
        self.core = MockCore(self.home)
        self.out = contextlib.redirect_stdout(io.StringIO())
        self.out.__enter__()
        self.addCleanup(self.out.__exit__, None, None, None)

    def prepared(self):
        plan = install.Installation(self.home, self.core)
        plan.choose(lambda _: "1,2")
        plan.prepare(self.work)
        return plan

    def test_persistent_extension_preserves_main_and_repeated_setup(self):
        plan = self.prepared()
        self.assertEqual(self.core.calls, [])
        out = json.loads(plan.payload)
        self.assertEqual(out["rules"][-2:], base_config()["rules"])
        self.assertEqual(out["dns"]["nameserver-policy"]["+.campus.example"], ["dhcp://en0"])
        self.assertEqual(out["listeners"][0]["proxy"], GROUP)
        self.assertEqual(out["proxy-groups"][0]["proxies"], ["REJECT"] + NODES)
        # Execute only this fixture's script, never a user's subscription.
        run = plan.extension + b'\nconsole.log(JSON.stringify(main(' + json_bytes(base_config()) + b',"123")));'
        result = json.loads(subprocess.check_output(["node", "-"], input=run))
        self.assertEqual(result.pop("custom"), "kept123")
        self.assertEqual(result, out)
        dest = install.backup_directory(self.support)
        plan.apply(self.work, dest, lambda work, upgrade: self.assertFalse(upgrade))
        self.assertEqual(self.core.calls, ["reload", "select"])
        self.assertEqual(self.core.current, NODES[0])
        self.assertEqual(stat.S_IMODE(dest.stat().st_mode), 0o700)
        self.assertEqual((dest / self.script.relative_to(self.home)).read_text(), EXTENSION)
        self.assertEqual(stat.S_IMODE((dest / "manifest.json").stat().st_mode), 0o600)
        code = json.loads(self.code.read_text())
        self.assertEqual(code["model"], "existing")
        self.assertEqual(code["env"]["OTHER"], "kept")
        self.assertEqual(code["sandbox"]["network"]["allowUnixSockets"], ["foo"])
        self.assertEqual(code["sandbox"]["network"]["socksProxyPort"], 17897)
        self.assertEqual(code["env"]["ALL_PROXY"], "socks5h://127.0.0.1:17897")
        repeat = self.prepared()
        self.assertEqual(repeat.extension, plan.extension)
        self.assertFalse(repeat.reload)
        repeat.apply(self.work, install.backup_directory(self.support), lambda *_: None)
        self.assertEqual(self.core.calls, ["reload", "select"])

    def test_rollback_when_guard_fails(self):
        original = [p.read_bytes() for p in [self.script, self.runtime, self.code]]
        plan = self.prepared()
        with self.assertRaises(SetupError):
            plan.apply(self.work, install.backup_directory(self.support),
                       lambda *_: (_ for _ in ()).throw(SetupError("failure")))
        self.assertEqual(self.core.config, base_config())
        self.assertEqual(self.core.calls, ["reload", "select", "reload"])
        self.assertEqual([p.read_bytes() for p in [self.script, self.runtime, self.code]], original)

    def test_rollback_when_selection_fails(self):
        plan = self.prepared()
        with patch.object(self.core, "select", side_effect=OSError), self.assertRaises(OSError):
            plan.apply(self.work, install.backup_directory(self.support), lambda *_: self.fail("unexpected install"))
        self.assertEqual(self.core.config, base_config())
        self.assertEqual(self.script.read_text(), EXTENSION)

    def test_preparation_does_not_apply_if_changed(self):
        plan = self.prepared()
        self.script.write_text("other edit")
        with self.assertRaises(SetupError):
            plan.apply(self.work, install.backup_directory(self.support), lambda *_: self.fail("unexpected install"))
        self.assertEqual(self.core.calls, [])
        self.assertEqual(self.script.read_text(), "other edit")

    def test_reject_settings_links_and_unsafe_profiles(self):
        self.code.unlink()
        self.code.symlink_to(self.runtime)
        with self.assertRaises(SetupError):
            install.Installation(self.home, self.core)
        self.assertEqual(self.core.calls, [])
        for uid, name in [("Script", "Script.js"), ("a", "../test.js"), ("a", "/tmp/some.js")]:
            data = {"current": "p", "items": [{"uid": "p", "option": {"script": uid}},
                                              {"uid": uid, "type": "script", "file": name}]}
            with self.assertRaises(SetupError):
                clash.profile_script(self.base, data)

    def test_no_reload_with_running_clients(self):
        report = {"corePeerPID": self.core.pid, "clashRunning": True, "tun": True,
                  "claudeRunning": False, "claudeCLIProcesses": [], "browsersUsingClaude": [],
                  "protectedDomains": ["claude.ai"]}
        for field, value in [("claudeRunning", True), ("claudeCLIProcesses", [3]),
                             ("browsersUsingClaude", ["SunBrowser"]), ("corePeerPID", 999)]:
            with patch.object(install, "snapshot", return_value={**report, field: value}), self.assertRaises(SetupError):
                install.confirm_idle(self.work, self.core)
        unknown = {"connections": [{"metadata": {"sniffHost": "api.claude.ai"}}]}
        with patch.object(install, "snapshot", return_value=report), patch.object(self.core, "request", return_value=unknown):
            with self.assertRaises(SetupError):
                install.confirm_idle(self.work, self.core)
        self.assertEqual(self.core.calls, [])

    def test_only_unique_entities_and_explicit_pair(self):
        cfg = base_config()
        cfg["proxies"].extend([cfg["proxies"][0], {"name": "D", "type": "vless", "dialer-proxy": "General"}])
        self.assertEqual(clash.eligible_nodes(cfg, {**self.core.proxies(), "D": {"type": "Vless"}}), NODES[1:])
        for choice in ["0", "1,1", "1,3", "1,2,3", "1;", "-1", ""]:
            with self.assertRaises(SetupError):
                clash.read_selection(choice, NODES + ["Test-02-备"])
        self.assertEqual(clash.read_selection("2,1", NODES), NODES[::-1])
        self.core.config["tun"]["enable"] = False
        with self.assertRaises(SetupError):
            install.Installation(self.home, self.core)

    def test_pair_names_stay_exact_across_languages(self):
        pair = ["Test-01-primary", "Test-01-backup"]
        self.assertEqual(clash.read_selection("1,2", pair), pair)
        self.assertEqual(clash.read_selection("2,1", pair), pair[::-1])
        self.assertEqual(clash.read_selection("1，2", NODES), NODES)
        self.assertEqual(clash.read_selection("1", ["Custom node"]), ["Custom node"])
        for second in (NODES[1], "Test-02-backup", "Test-01-primary", "Other-01-backup"):
            with self.assertRaises(SetupError):
                clash.read_selection("1,2", [pair[0], second])

    def test_unowned_or_edited_extension_not_replaced(self):
        template = clash.template_for(NODES, 17897)
        source = clash.wrap_extension(EXTENSION, template)
        with self.assertRaises(SetupError):
            clash.original_extension(source + "// manual change")
        with self.assertRaises(SetupError):
            clash.render({"listeners": [{"name": clash.LISTENER}]}, EXTENSION, NODES, 17897)
        previous = template.split("function main(", 1)[0] + EXTENSION.replace("return config;", "return applyClaudeProtection(config);")
        self.assertEqual(clash.original_extension(previous), (EXTENSION, True))

    def legacy_setup(self, port):
        source = V120.replace(" = [];", " = " + json.dumps(NODES) + ";", 1)
        source = source.replace("CLAUDE_PORT = 17897", f"CLAUDE_PORT = {port}")
        self.script.write_text(source)
        self.core.config = run_fixture(source, base_config())
        self.core.current = NODES[0]
        self.runtime.write_bytes(json_bytes(self.core.config))
        guard = self.support / "ClaudeProxyGuard"
        guard.mkdir()
        (guard / "settings.json").write_bytes(json_bytes({
            "policy": "tun", "socketPath": "auto", "connectivity": {"enabled": False},
            "pinnedProxy": {"port": port, "group": GROUP, "nodeType": "Vless", "allowedNodes": NODES},
            "action": {"mode": "alert-only"}}))
        (guard / "VERSION").write_text("Claude TUN Guard 1.2.0\n")
        (guard / "claude-proxy-guard").write_text("fixture")
        (guard / "ClaudeProxyGuard.swift").write_text("// v1.2.0 source fixture\n")
        agent = self.home / "Library/LaunchAgents/local.claude-proxy-guard.plist"
        agent.parent.mkdir()
        agent.write_text("fixture")

    def test_v120_direct_upgrade_matches_a_clean_v2_install(self):
        self.legacy_setup(18999)
        old = self.script.read_bytes()
        before = self.runtime.read_bytes()
        plan = self.prepared()
        self.assertTrue(plan.upgrade and plan.reload)
        self.assertEqual(plan.port, 18999)
        self.assertEqual(self.script.read_bytes(), old)
        self.assertEqual(self.runtime.read_bytes(), before)
        self.assertEqual(self.core.calls, [])
        expected = run_fixture(clash.template_for(NODES, 18999), base_config())
        self.assertEqual(json.loads(plan.payload), expected)
        self.assertEqual(run_fixture(plan.extension.decode(), base_config()), expected)
        self.assertEqual(expected["proxy-groups"][0]["proxies"], ["REJECT"] + NODES)
        settings = json.loads(plan.settings)
        self.assertEqual(settings["action"]["mode"], "alert-only")
        self.assertEqual(settings["pinnedProxy"]["nodeType"], "Vless")
        self.assertEqual(json.loads(plan.code_data)["sandbox"]["network"]["socksProxyPort"], 18999)
        backup = install.backup_directory(self.support)
        plan.apply(self.work, backup, lambda _, upgrade: self.assertTrue(upgrade))
        self.assertEqual((backup / self.script.relative_to(self.home)).read_bytes(), old)
        self.assertEqual((backup / self.runtime.relative_to(self.home)).read_bytes(), before)
        saved_source = backup / (plan.guard / "ClaudeProxyGuard.swift").relative_to(self.home)
        self.assertEqual(saved_source.read_text(), "// v1.2.0 source fixture\n")
        self.assertFalse(self.prepared().reload)

    def test_v120_upgrade_failure_restores_script_rules_code_and_selection(self):
        self.legacy_setup(17897)
        paths = [self.script, self.runtime, self.code]
        before = [p.read_bytes() for p in paths]
        self.core.current = NODES[1]
        plan = self.prepared()
        def fail(work, upgrade):
            self.assertTrue(upgrade)
            self.assertEqual(self.core.current, NODES[0])
            raise SetupError("verification failed")
        with self.assertRaisesRegex(SetupError, "verification failed"):
            plan.apply(self.work, install.backup_directory(self.support), fail)
        self.assertEqual([p.read_bytes() for p in paths], before)
        self.assertEqual(self.core.config, json.loads(before[1]))
        self.assertEqual(self.core.current, NODES[1])

    def test_english_preview_upgrade(self):
        preview = clash.template_for(NODES, 18999).replace("Guard 2.1.0-rc.1.", "Guard 2.0.0.", 1)
        self.assertIn("Guard 2.0.0.", preview)
        self.assertEqual(clash.original_extension(preview), ("", True))
        with self.assertRaises(SetupError):
            clash.original_extension(preview.replace("vless", "untrusted", 1))

    def test_v120_literal_settings_and_line_endings(self):
        custom = V120.replace(" = [];", """ = [
  "A, B", 'C [D]', "quote\\"",
];""", 1).replace("CLAUDE_PORT = 17897", "CLAUDE_PORT=18999")
        for source in [V120, custom, "\ufeff" + custom.replace("\n", "\r\n").rstrip()]:
            self.assertEqual(clash.original_extension(source), ("", True))

    def test_v120_local_main_preserves_custom_logic(self):
        merged = V120.split("function main(", 1)[0] + EXTENSION.replace(
            "return config;", "return applyClaudeProtection(config);")
        self.assertEqual(clash.original_extension(merged), (EXTENSION, True))
        new, _ = clash.render(base_config(), merged, NODES, 17897)
        self.assertEqual(run_fixture(new.decode(), base_config())["custom"], "kept123")

    def test_unknown_legacy_code_is_not_overwritten(self):
        self.legacy_setup(17897)
        before = self.runtime.read_bytes()
        for source in [V120.replace("nodes.concat", "custom.concat"),
                       V120.replace(" = [];", " = [chooseNode()];", 1),
                       V120.replace(" = [];", " = []; configure(); var more = [];", 1),
                       V120.replace("var CLAUDE_PORT = 17897;", "var CLAUDE_PORT = 0;"),
                       V120.replace("1.2.0", "1.2.1"),
                       V120.replace("applyClaudeProtection(config);", "custom(config);")]:
            self.script.write_text(source)
            with self.assertRaises(SetupError):
                self.prepared()
            self.assertEqual(self.script.read_text(), source)
            self.assertEqual(self.runtime.read_bytes(), before)
            self.assertFalse(self.core.calls)

    def test_v120_keeps_custom_rules_and_rejects_ambiguous_listener(self):
        self.legacy_setup(17897)
        old = self.core.config
        extra = "DOMAIN-SUFFIX,custom.example,General"
        old["rules"].insert(30, extra)
        _, upgraded = clash.render(old, self.script.read_text(), NODES, 17897)
        self.assertEqual(upgraded["rules"][-3:], [extra] + base_config()["rules"])
        for change in [{"port": 17900}, {"udp": True}, {"type": "socks"}, {"listen": "0.0.0.0"}]:
            listener = {**old["listeners"][0], **change}
            with self.assertRaises(SetupError):
                clash.render({**old, "listeners": [listener]}, self.script.read_text(), NODES, 17897)

    def test_122_overlay_preserves_campus_rules_and_custom_code_preferences(self):
        self.legacy_setup(17897)
        guard = self.support / "ClaudeProxyGuard"
        (guard / "VERSION").write_text("Claude TUN Guard 1.2.2\n")
        old = json.loads((guard / "settings.json").read_text())
        old.pop("action")
        old["reopenAfterProtection"] = True
        (guard / "settings.json").write_bytes(json_bytes(old))
        global_js = self.base / "profiles/Script.js"
        sentinel = f'// CLAUDE_PINNED_NODES CLAUDE_GUARD_GROUP {GROUP} {clash.LISTENER}\n'
        global_js.write_text(sentinel)
        self.script.write_text('function main(config) {\n'
                               '  const i = config.rules.findIndex(r => r.indexOf("CLAUDE_PROXY_OR_BLOCK") >= 0);\n'
                               '  config.rules.splice(i+1, 0, "DOMAIN,library.example,DIRECT");\n'
                               '  return config;\n}\n')
        self.core.config["proxy-groups"][0].pop("disable-udp")
        self.core.config["rules"] = self.core.config["rules"][:7] + base_config()["rules"]
        self.runtime.write_bytes(json_bytes(self.core.config))
        code = {"env": {"GIT_CONFIG_COUNT": "6"}, "sandbox": {"filesystem": {"allowWrite": ["~/Research"]},
                "network": {"allowUnixSockets": ["/private/tmp/test-only.sock"]}},
                "permissions": {"deny": ["Edit(~/.zshrc)"]}}
        self.code.write_bytes(json_bytes(code))
        with self.assertRaises(SetupError):
            self.prepared()
        plan = install.Installation(self.home, self.core, adopt_legacy=True)
        plan.choose(lambda _: "1,2")
        plan.prepare(self.work)
        self.assertTrue(json.loads(plan.settings)["reopenAfterProtection"])
        candidate = json.loads(plan.payload)
        self.assertEqual(candidate["proxy-groups"][0]["proxies"], ["REJECT"] + NODES)
        self.assertTrue(candidate["proxy-groups"][0]["disable-udp"])
        self.assertEqual(len(candidate["listeners"]), 1)
        self.assertIn("DOMAIN-SUFFIX,claude.app," + GROUP, candidate["rules"][:10])
        live = run_fixture(plan.extension.decode(), self.core.config)
        self.assertIn("DOMAIN,library.example,DIRECT", live["rules"])
        self.assertIn("DOMAIN-SUFFIX,campus.example,DIRECT", live["rules"])
        self.assertEqual(live["rules"][:10], candidate["rules"][:10])
        self.assertEqual(global_js.read_text(), sentinel)
        self.assertEqual(self.core.calls, [])
        upgraded = json.loads(plan.code_data)
        self.assertEqual(upgraded["env"]["GIT_CONFIG_COUNT"], "6")
        self.assertEqual(upgraded["permissions"], code["permissions"])
        self.assertEqual(upgraded["sandbox"]["filesystem"], code["sandbox"]["filesystem"])
        self.assertEqual(upgraded["sandbox"]["network"]["allowUnixSockets"], ["/private/tmp/test-only.sock"])
        before = self.script.read_bytes()
        with self.assertRaises(KeyboardInterrupt):
            plan.apply(self.work, install.backup_directory(self.support),
                       lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))
        self.assertEqual(global_js.read_text(), sentinel)
        self.assertEqual(self.script.read_bytes(), before)
        self.assertEqual(json.loads(self.code.read_text()), code)
        self.core.config["listeners"][0]["listen"] = "0.0.0.0"
        with self.assertRaises(SetupError):
            clash.render(self.core.config, before.decode(), NODES, 17897, old["pinnedProxy"])

    def test_code_and_guard_follow_custom_port(self):
        opt = json.loads(install.code_settings(None, 18999))
        self.assertEqual(opt["sandbox"]["network"]["httpProxyPort"], 18999)
        self.assertEqual(opt["env"]["http_proxy"], "http://127.0.0.1:18999")
        old = json.loads((self.home / "settings.example.json").read_text())
        old["action"]["mode"] = "alert-only"
        settings = json.loads(install.guard_settings(json_bytes(old), NODES, 18999, "/tmp/test.sock"))
        self.assertEqual(settings["action"]["mode"], "alert-only")
        self.assertEqual(settings["pinnedProxy"]["port"], 18999)
        self.assertEqual(settings["pinnedProxy"]["allowedNodes"], NODES)

    def test_plan_and_cancel_do_not_build_or_apply(self):
        with contextlib.ExitStack() as mocks:
            mocks.enter_context(patch.object(install.Path, "home", return_value=self.home))
            mocks.enter_context(patch.object(install, "control_socket", return_value=self.core.path))
            mocks.enter_context(patch.object(install, "Controller", return_value=self.core))
            build = mocks.enter_context(patch.object(install, "build_guard"))
            mocks.enter_context(patch.object(sys, "stdin", io.StringIO("1\nn\n")))
            self.assertEqual(install.main(["--plan"]), 0)
            with self.assertRaisesRegex(SetupError, "Canceled"):
                install.main(["--auto", "--ads-id", "mock"])
            build.assert_not_called()
        self.assertEqual(self.core.calls, [])
        self.assertFalse((self.support / "ClaudeProtectBackups").exists())
        self.assertEqual(self.script.read_text(), EXTENSION)

    def test_fresh_install_runs_in_order_and_ads_failure_is_separate(self):
        steps = []

        def build(work):
            steps.append("build")
            binary = work / "claude-proxy-guard"
            binary.write_text('#!/bin/zsh\n[[ "$3" == --validate-config ]]\n')
            binary.chmod(0o700)

        def activate(work, upgrade):
            self.assertFalse(upgrade)
            self.assertEqual(self.core.current, NODES[0])
            self.assertEqual(json.loads((work / "settings.json").read_text())["pinnedProxy"]["allowedNodes"], NODES)
            self.assertEqual(json.loads(self.code.read_text())["env"]["HTTP_PROXY"], "http://127.0.0.1:17897")
            steps.append("install")

        def incomplete(uid, api_port, port, backup):
            self.assertEqual((uid, api_port, port), ("fixture", 50325, 17897))
            self.assertTrue((backup / "manifest.json").is_file())
            steps.append("ads")
            return 2

        with contextlib.ExitStack() as mocks:
            mocks.enter_context(patch.object(install.Path, "home", return_value=self.home))
            mocks.enter_context(patch.object(install, "control_socket", return_value=self.core.path))
            mocks.enter_context(patch.object(install, "Controller", return_value=self.core))
            mocks.enter_context(patch.object(install, "build_guard", side_effect=build))
            mocks.enter_context(patch.object(install, "install_guard", side_effect=activate))
            mocks.enter_context(patch.object(install, "confirm_idle", side_effect=lambda *_: steps.append("idle")))
            mocks.enter_context(patch.object(ads, "run", side_effect=incomplete))
            mocks.enter_context(patch.object(sys, "stdin", io.StringIO("1,2\ny\n")))
            self.assertEqual(install.main(["--auto", "--ads-id", "fixture"]), 2)
        self.assertEqual(steps, ["build", "idle", "install", "ads"])
        self.assertEqual(self.core.calls, ["reload", "select"])

    def test_guard_failure_preserves_concurrent_code_edits(self):
        def fail(work, upgrade):
            self.code.write_text("external change")
            raise SetupError("failure")

        plan = self.prepared()
        with self.assertRaises(SetupError):
            plan.apply(self.work, install.backup_directory(self.support), fail)
        self.assertEqual(self.core.config, base_config())
        self.assertEqual(self.code.read_text(), "external change")

    def test_upgrade_restores_selection_on_failure(self):
        plan = self.prepared()
        plan.apply(self.work, install.backup_directory(self.support), lambda *_: None)
        prior = self.runtime.read_bytes()
        plan.guard.mkdir()
        agent = self.home / "Library/LaunchAgents/local.claude-proxy-guard.plist"
        agent.parent.mkdir()
        agent.write_text("fixture")
        for filename in ["VERSION", "claude-proxy-guard"]:
            (plan.guard / filename).write_text("fixture")
        (plan.guard / "settings.json").write_bytes(plan.settings)
        upgrade = install.Installation(self.home, self.core)
        upgrade.choose(lambda _: "2,1")
        upgrade.prepare(self.work)
        self.assertTrue(upgrade.upgrade)
        with self.assertRaises(KeyboardInterrupt):
            upgrade.apply(self.work, install.backup_directory(self.support),
                          lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))
        self.assertEqual(self.core.current, NODES[0])
        self.assertEqual(self.runtime.read_bytes(), prior)


    def test_launch_entry_and_failed_postcheck_in_synthetic_home(self):
        # Exercise the real Finder dispatch and installation transaction. Substitute
        # launchctl before invoking anything; never load a real agent or controller.
        package = self.home / "Fixture Package"
        lib = package / "lib"
        lib.mkdir(parents=True)
        stage = self.home / "prepared"
        stage.mkdir(mode=0o700)
        env = dict(os.environ, HOME=str(self.home), TMPDIR=str(self.work), FAKE_BIN=str(stage))
        for filename in ["Install.command", "Status.command", "Uninstall.command", "lib/common.zsh"]:
            if filename.endswith(".command"):
                self.assertTrue(os.access(ROOT / filename, os.X_OK), filename)
            text = (ROOT / filename).read_text().replace("/bin/launchctl", '"$FAKE_BIN/launchctl"')
            text = text.replace("/usr/bin/codesign", '"$FAKE_BIN/codesign"')
            self.assertNotIn("/bin/launchctl", text)
            (package / filename).write_text(text)
        (package / "VERSION").write_text("Claude-Guard 2.0.0\n")
        (lib / "auto_install.py").write_text('print("auto-dispatch")\n')
        cmd = ["/bin/zsh", "-f", str(package / "Install.command")]
        self.assertIn("auto-dispatch", subprocess.check_output(cmd, env=env, text=True))
        invalid = subprocess.run(cmd + ["--reset-settings"], env=env, capture_output=True, text=True)
        self.assertNotEqual(invalid.returncode, 0)
        self.assertIn("--reset-settings requires --upgrade", invalid.stderr)
        (stage / "codesign").write_text("#!/bin/zsh\nexit 0\n")
        (stage / "launchctl").write_text("""#!/bin/zsh
marker="$FAKE_BIN/running"
case "$1" in
    print) [[ -e "$marker" ]] || exit 1; print 'state = running'
        print "program = $HOME/Library/Application Support/ClaudeProxyGuard/claude-proxy-guard" ;;
    bootstrap|kickstart) touch "$marker" ;;
    bootout) rm -f "$marker" ;;
    *) exit 2 ;;
esac
""")
        (stage / "claude-proxy-guard").write_text("""#!/bin/zsh
case "$1" in
    --version) print 'Claude-Guard 2.0.0' ;;
    --config)
        case "$3" in
            --validate-config) exit 0 ;;
            --print-merged-settings) cat "$2" ;;
            --status)
                if [[ "$2" == "$HOME"/*ClaudeProxyGuard/settings.json && -f "$FAKE_BIN/fail" ]]; then
                    print '{"decision":"direct-mode","explanation":"fixture failure"}'
                else
                    print '{"decision":"configured-awaiting-connection","pinnedCheck":"awaiting-connection","listenerCheck":"awaiting-connection","pinnedSelection":"node"}'
                fi ;;
            *) exit 3 ;;
        esac ;;
    *) exit 4 ;;
esac
""")
        for binary in ["launchctl", "codesign", "claude-proxy-guard"]:
            (stage / binary).chmod(0o700)
        settings = install.guard_settings(None, NODES, 17897, self.core.path)
        (stage / "settings.json").write_bytes(settings)
        cmd.append(f"--setup-dir={stage}")
        guard = self.support / "ClaudeProxyGuard"
        agent = self.home / "Library/LaunchAgents/local.claude-proxy-guard.plist"
        (stage / "fail").touch()
        first = subprocess.run(cmd, env=env, capture_output=True, text=True)
        self.assertNotEqual(first.returncode, 0)
        self.assertIn("fixture failure", first.stderr)
        self.assertFalse(agent.exists() or guard.exists() or (stage / "running").exists(),
                         (agent.exists(), guard.exists(), (stage / "running").exists(), first.stderr))
        (stage / "fail").unlink()
        second = subprocess.run(cmd, env=env, capture_output=True, text=True)
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertTrue(agent.exists() and (stage / "running").exists())
        self.assertEqual((guard / "settings.json").read_bytes(), settings)
        (guard / "settings.json.bak").write_text("previous backup")
        (stage / "fail").touch()
        (stage / "settings.json").write_bytes(install.guard_settings(None, NODES[::-1], 17897, self.core.path))
        third = subprocess.run(cmd + ["--upgrade", "--reset-settings"], env=env, capture_output=True, text=True)
        self.assertNotEqual(third.returncode, 0)
        self.assertIn("fixture failure", third.stderr)
        self.assertEqual((guard / "settings.json").read_bytes(), settings)
        self.assertEqual((guard / "settings.json.bak").read_text(), "previous backup")
        self.assertTrue(agent.exists() and (stage / "running").exists())
        self.assertIn("Status.command", third.stderr)
        (stage / "fail").unlink()
        status = subprocess.check_output(["/bin/zsh", "-f", str(package / "Status.command")], env=env, text=True)
        self.assertIn("configured-awaiting-connection", status)
        uninstall = ["/bin/zsh", "-f", str(package / "Uninstall.command")]
        removed = subprocess.check_output(uninstall, env=env, text=True)
        self.assertIn("ClaudeProxyGuard-disabled-", removed)
        self.assertFalse(agent.exists() or guard.exists() or (stage / "running").exists())
        self.assertIn("not installed", subprocess.check_output(uninstall, env=env, text=True))


class FakeAds:
    def __init__(self):
        self.calls = []
        self.state = "Inactive"
        self.row = {"profile_id": "fixture", "name": "Mock", "password": "ignored",
                    "user_proxy_config": {"proxy_soft": "no_proxy"}}

    def request(self, endpoint, data=None):
        self.calls.append((endpoint, data))
        if endpoint == "list":
            return {"list": [dict(self.row)]}
        if endpoint.startswith("active?"):
            return {"status": self.state}
        assert endpoint == "update"
        self.row.update(data)


class AdsTests(unittest.TestCase):
    def test_changes_only_one_inactive_profile_and_reads_back(self):
        with tempfile.TemporaryDirectory(dir="/tmp") as folder:
            api = FakeAds()
            ads.configure(api, "fixture", 18999, Path(folder), lambda _: "y")
            updates = [payload for name, payload in api.calls if name == "update"]
            self.assertEqual(len(updates), 1)
            self.assertEqual(set(updates[0]), {"profile_id", "user_proxy_config"})
            self.assertTrue(ads.matches(api.row, 18999))
            self.assertEqual(api.calls[-1][0], "list")
            self.assertNotIn("ignored", (Path(folder) / "adspower-before.json").read_text())
            ads.configure(api, "fixture", 18999, Path(folder), lambda _: self.fail("unexpected write"))
            self.assertEqual(sum(name == "update" for name, _ in api.calls), 1)

    def test_refuses_running_shared_proxy_or_wrong_id(self):
        for override in [{"profile_id": "different"}, {"fbcc_proxy_acc_id": "123"},
                         {"user_proxy_config": {"proxy_soft": "other"}}, {"active": True}]:
            api = FakeAds()
            api.row.update(override)
            if override.get("active"):
                api.state = "Active"
            with self.assertRaises(SetupError):
                ads.configure(api, "fixture", 17897, Path("/nonexistent"), lambda _: "y")
            self.assertFalse(any(k == "update" for k, _ in api.calls))

    def test_manual_fallback_is_explicit(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), patch.object(ads.sys.stdin, "isatty", return_value=False):
            self.assertEqual(ads.run("fixture", 50325, 17897, None), 2)
        self.assertIn("Required for AdsPower users", out.getvalue())
        self.assertIn("has not verified the public exit IP", out.getvalue())


if __name__ == "__main__":
    unittest.main(verbosity=2)
