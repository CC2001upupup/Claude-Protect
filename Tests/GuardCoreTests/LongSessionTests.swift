import Foundation
import Darwin
import Testing
@testable import GuardCore

@Suite struct LongSessionTests {
    private func sample() throws -> Snapshot {
        var s = Snapshot(clashRunning: true, coreAvailable: true, directMode: false, systemProxy: true,
                         tun: true, proxyMode: "rule", tunDevice: "utun-test")
        let peer = try #require(CoreIdentity(pid: getpid()))
        s.coreIdentity = peer
        s.pinnedSelection = "primary"
        s.listenerOwned = true
        s.strictRoute = true
        s.nodeAlive = true
        s.uplink = .present
        s.listenerCheck = .awaiting
        return s
    }

    @Test func observedDirectRouteRequiresDesktopAttribution() {
        let desktop = "/Applications/Claude.app/Contents/MacOS/Claude"
        let embedded = expandHome("~/Library/Application Support/Claude/claude-code-fixed/1/claude.app/Contents/MacOS/claude")
        func direct(_ path: String, _ host: String = "api.anthropic.com", _ leaf: String = "DIRECT") -> Bool {
            directDesktopFlow([["chains": [leaf], "metadata": ["processPath": path, "sniffHost": host]]],
                              domains: defaultProtectedDomains)
        }
        #expect(direct(desktop))
        #expect(direct(embedded, "claude.ai.", "COMPATIBLE"))
        #expect(!direct(desktop, "claude.ai.example.org"))
        #expect(!direct("/Applications/Browser.app/Contents/MacOS/Browser"))
        #expect(!direct(""))
        #expect(!direct(desktop, "claude.ai", "REJECT"))
    }

    @Test func migrateDesktopOnly() throws {
        let input = Data(#"{"policy":"tun","reopenAfterProtection":true,"connectivity":{"enabled":false},"pinnedProxy":{"port":17897,"group":"G","nodeType":"Vless","allowedNodes":["primary"]}}"#.utf8)
        let merged = try mergedSettings(input)
        let s = try Settings.parse(merged)
        #expect(s.canReopenDesktop && !s.targets.cli.enabled && !s.connectivity.enabled)
        #expect(try mergedSettings(merged) == merged)
        var alert = s
        alert.action.mode = .alertOnly
        #expect(!alert.canReopenDesktop)
        var disabled = s
        disabled.reopenAfterProtection = false
        #expect(!disabled.canReopenDesktop)
    }

    @Test func delayedTableNeverCountsTimerTicksAsFailures() throws {
        var s = try sample()
        var state = LocalCoreCheck()
        let baseline = VerifiedTUN(device: "utun-test", core: s.coreIdentity, routes: [])
        func tick(_ time: Double) -> Decision {
            state.decision(for: s, policy: .tun, now: time, verified: baseline, evidence: .active)
        }
        #expect(tick(0) == .awaiting)
        s.pinnedIssue = .pinUnverified
        s.onlyTableDelay = true
        s.readingTables = true
        for i in 1...9 { #expect(tick(Double(i)) == .pinChecking) }
        #expect(state.recheck.polls == 0)
        s.readingTables = false
        #expect(tick(10) == .pinChecking)
        #expect(tick(21) == .pinChecking)
        #expect(tick(32) == .pinUnverified)
        s.pinnedIssue = nil
        s.onlyTableDelay = false
        #expect(tick(33) == .awaiting)
        #expect(state.recheck.polls == 0)
    }

    @Test func offlineNeedsPriorValidationAndNoAlternateUplink() throws {
        var s = try sample()
        var state = LocalCoreCheck()
        let ref = VerifiedTUN(device: "utun-test", core: s.coreIdentity, routes: [])
        func tick(_ t: Double) -> Decision {
            state.decision(for: s, policy: .tun, now: t, verified: ref, evidence: .active)
        }
        s.uplink = .absent
        s.onlyTableDelay = true
        s.pinnedIssue = .pinUnverified
        #expect(tick(0) == .pinChecking)
        s.pinnedIssue = nil
        #expect(tick(1) == .awaiting)
        s.pinnedIssue = .pinUnverified
        for time in [10.0, 80, 500, 86400] { #expect(tick(time) == .offline) }
        s.uplink = .unknown
        #expect(tick(86401) == .pinChecking)
        s.uplink = .present
        #expect(tick(86410) == .pinChecking)
        #expect(tick(86432) == .pinUnverified)
        s.directMode = true
        #expect(tick(86433) == .direct)
    }

    @Test func recoveryUsesFreshStaticPathWithoutRequiringANewConnection() throws {
        var s = try sample()
        var config = Settings()
        config.pinnedProxy = PinnedProxy(port: 17897, group: group, allowedNodes: ["primary", "other"])
        config.reopenAfterProtection = true
        var window = RecoveryWindow()
        func ready(_ t: Double, mismatch: Bool = false, evidence: TUNEvidence = .active) -> Bool {
            window.ready(s, decision: .awaiting, evidence: evidence, settings: config, bindingIncident: mismatch, now: t)
        }
        for i in 0...8 { #expect(!ready(Double(i), mismatch: true)) }
        for i in 9...13 { #expect(!ready(Double(i))) }
        #expect(ready(14))
        #expect(!s.pinVerified) // Startup eligibility never upgrades observed binding status.
        s.pinnedSelection = "other"
        #expect(!ready(15))
        s.nodeAlive = false
        #expect(!ready(16))
        s.nodeAlive = true
        s.pinnedSelection = "REJECT"
        #expect(!ready(17))
        s.pinnedSelection = "primary"
        #expect(!ready(18, evidence: .inconclusive))
        s.uplink = .absent
        #expect(!ready(19))
        s.uplink = .present
        s.strictRoute = false
        #expect(!ready(20))
        s.strictRoute = true
        s.systemProxy = false
        #expect(!ready(21))
        s.systemProxy = true
        s.directHazard = true
        #expect(!ready(22))
    }

    @Test func mockDesktopReopensOnceWithNoRealLaunch() throws {
        final class Fixture: DesktopTicket {
            let url = URL(fileURLWithPath: "/mock/Fixture.app")
            var terminated = false
            var replaced = false
            func matches(_ identifier: String) -> Bool { !replaced && identifier == claudeID }
        }
        let app = Fixture()
        var now = 0.0, running = false
        var opened = [URL]()
        let recovery = DesktopRecovery(clock: { now }, running: { running }, launch: { url, _ in opened.append(url) })
        var settings = Settings()
        settings.reopenAfterProtection = true
        settings.pinnedProxy = PinnedProxy(port: 17897, group: group, allowedNodes: ["primary"])
        let snapshot = try sample()
        func tick(_ t: Int, pending: Bool = false, dry: Bool = false) {
            now = Double(t)
            var s = snapshot
            if pending {
                s.readingTables = true
                s.onlyTableDelay = true
                s.pinnedIssue = .pinUnverified
                s.verificationDetail = "/rules:pending"
            }
            recovery.observe(s, decision: pending ? .pinChecking : .awaiting,
                             evidence: pending ? .inconclusive : .active, bindingIncident: false,
                             settings: settings, dryRun: dry, log: { _ in })
        }
        for t in 0...6 { tick(t) } // A manual exit does not arm anything.
        recovery.arm(app)
        for t in 7...13 { tick(t) }
        #expect(opened.isEmpty && recovery.waiting)
        app.terminated = true
        for t in 14...19 { tick(t, pending: t % 2 == 1) }
        #expect(opened.isEmpty)
        tick(20)
        #expect(opened == [app.url] && !recovery.waiting)
        recovery.arm(app)
        for t in 21...79 { tick(t) }
        #expect(opened.count == 1)
        running = true
        tick(80)
        #expect(!recovery.waiting)
        running = false
        app.replaced = true
        recovery.arm(app)
        for t in 81...89 { tick(t) }
        #expect(!recovery.waiting)
        app.replaced = false
        recovery.arm(app)
        tick(90, dry: true)
        for t in 91...99 { tick(t) }
        #expect(opened.count == 1 && !recovery.waiting)
    }

    @Test func oneRequestPerEndpointAndNoReuseAfterExpiry() throws {
        let peer = try #require(CoreIdentity(pid: getpid()))
        let gate = DispatchSemaphore(value: 0)
        let began = DispatchSemaphore(value: 0)
        var now = 0.0
        let reads = ControlReads(wait: 0.002, now: { now }) { path, _, _, _ in
            began.signal()
            _ = gate.wait(timeout: .now() + 4)
            return ControlReads.Result(object: ["path": path])
        }
        #expect(reads.read(socket: "mock", peer: peer).pending)
        for _ in 0..<2 { #expect(began.wait(timeout: .now() + 2) == .success) }
        for _ in 0..<6 { #expect(reads.read(socket: "mock", peer: peer).pending) }
        #expect(began.wait(timeout: .now() + 0.01) == .timedOut)
        now = 14
        let expired = reads.read(socket: "mock", peer: peer)
        #expect(!expired.pending && expired.rules?.issue == "tables:expired-or-core-changed")
        gate.signal()
        gate.signal()
        let next = reads.read(socket: "mock", peer: peer)
        #expect(next.pending)
        gate.signal()
        gate.signal()
        var complete = next
        for _ in 0..<40 where complete.pending { complete = reads.read(socket: "mock", peer: peer) }
        #expect(complete.rules?.object?["path"] as? String == "/rules")
        #expect(complete.connections?.object?["path"] as? String == "/connections")
    }
}
