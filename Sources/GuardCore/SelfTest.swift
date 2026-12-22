import Foundation

/// A quick check of the installed binary's safety-critical decisions on this Mac.
/// The full suite is `swift test`, which needs the package sources.
enum SelfTest {
    static func run() -> Bool {
        var failures = 0
        func check(_ name: String, _ passed: Bool) {
            print("\(passed ? "PASS" : "FAIL") \(name)")
            if !passed { failures += 1 }
        }
        let pin = PinnedProxy(port: 17897, group: "Pinned", allowedNodes: ["main"])
        func proxies(now: String) -> [String: [String: Any]] {
            ["Pinned": ["type": "Selector", "all": ["REJECT", "main"], "now": now],
             "main": ["type": "Vless"], "REJECT": ["type": "Reject"], "DIRECT": ["type": "Direct"]]
        }
        check("Dedicated group selection", verifiedSelection(pin, proxies: proxies(now: "main")) == "main" &&
            verifiedSelection(pin, proxies: proxies(now: "DIRECT")) == nil)

        let domains = defaultProtectedDomains
        let none = ClaudeProcessProfile(paths: [])
        let good = domains.map { ["type": "DomainSuffix", "payload": $0, "proxy": "Pinned"] }
        let unrelated = [["type": "DomainSuffix", "payload": "example.com", "proxy": "DIRECT"]]
        let opaque = [["type": "RuleSet", "payload": "x", "proxy": "DIRECT"]]
        func verdict(_ rules: [[String: Any]]) -> RuleVerdict { RuleMatcher(rules).verdict(domains: domains, group: "Pinned", processes: none) }
        var opaqueRejected = false
        if case .unverifiable = verdict(opaque + good) { opaqueRejected = true }
        check("Routing rule simulation", verdict(unrelated + good) == .pinned && opaqueRejected && verdict([]) != .pinned)

        let unsafeUDP = RuleMatcher(good + [["type": "Match", "payload": "", "proxy": "DIRECT"]])
        check("UDP fallback to DIRECT", unsafeUDP.verdict(domains: domains, group: "Pinned", processes: none, skipGroupUDP: true) != .pinned)
        check("Refuse to start without a dedicated proxy configuration", (try? Settings.parse(Data("{}".utf8))) == nil)

        let on = Snapshot(clashRunning: true, coreAvailable: true, directMode: false, systemProxy: false, tun: true)
        var off = on, direct = on, closed = on
        off.tun = false
        direct.directMode = true
        closed.clashRunning = false
        check("Protection decisions", decide(on, policy: .tun) == .healthy && decide(off, policy: .tun) == .tunOff &&
            decide(direct, policy: .tun) == .direct && decide(closed, policy: .tun) == .clashClosed)

        var planner = ActionPlanner()
        let action = ActionSettings(mode: .enforce)
        func step(_ decision: Decision, _ now: Double) -> ActionPlanner.Step {
            planner.next(decision: decision, immediate: decision.isImmediate, verified: !decision.shouldTerminate,
                         hasTargets: true, settings: action, now: now)
        }
        check("Countdown and immediate quit", step(.pinGroup, 0) == .warn(seconds: 10) && step(.healthy, 5) == .recovered &&
            step(.pinGroup, 6) == .warn(seconds: 10) && step(.pinGroup, 16) == .terminate &&
            step(.healthy, 17) == .none && step(.pinPort, 18) == .terminate && step(.tunOff, 19) == .terminate)

        check("Core process identification", executablePath(for: getpid()).map {
            ApplicationProcessMonitor(expectedPaths: [$0]).isRunning() } == true && processOwner(getpid()) == getuid())
        check("System listener table access", kernelListeners() != nil || listenerTable() != nil)
        return failures == 0
    }
}
