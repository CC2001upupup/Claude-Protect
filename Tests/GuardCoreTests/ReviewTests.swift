import Foundation
import Testing
@testable import GuardCore

@Suite struct ReviewTests {
    @Test("Two exact domains cannot cover all subdomains")
    func exactDomainsDontCoverAllSubdomains() {
        let two = [rule("Domain", "claude.ai", group), rule("Domain", "api.claude.ai", group)]
        let rules = two + Array(domainRules.dropFirst()) + [rule("Match", "", "DIRECT")]
        let flow = RuleMatcher.Flow(host: "www.claude.ai", udp: false, process: nil)
        #expect(RuleMatcher(rules).verdict(for: flow, group: group).isMisrouted)
        #expect(verdict(rules) != .pinned)
    }

    @Test("A DIRECT keyword rule can affect a single subdomain")
    func catchesKeywordOnSubdomain() {
        let rules = [rule("DomainKeyword", "statsig", "DIRECT")] + domainRules
        let flow = RuleMatcher.Flow(host: "statsig.anthropic.com", udp: false, process: nil)
        #expect(RuleMatcher(rules).verdict(for: flow, group: group).isMisrouted)
        #expect(verdict(rules) != .pinned)
    }

    @Test("An observed direct browser connection cannot count as protected")
    func browserFlowConflict() {
        let path = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        let rules = [rule("ProcessName", "Google Chrome Helper", "DIRECT")] + domainRules
        let flow = RuleMatcher.Flow(host: "claude.ai", udp: false, process: path)
        let rows: [[String: Any]] = [["chains": ["DIRECT"], "metadata": ["host": flow.host, "processPath": path]]]
        let observed = parseConnections(rows, domains: defaultProtectedDomains, claudePatterns: [],
                                        browserPatterns: TargetSettings().browsers.pathPatterns)
        #expect(observed.browsers == ["Google Chrome"])
        #expect(observed.unsafeBrowsers == ["Google Chrome"])
        #expect(RuleMatcher(rules).verdict(for: flow, group: group).isMisrouted)
        #expect(verdict(rules) != .pinned)
    }

    @Test("Keep the last settings when a hot reload drops the dedicated proxy")
    func missingPinOnReload() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var start = Settings()
        start.pinnedProxy = PinnedProxy(port: 17897, group: "G", allowedNodes: ["N"])
        start.socketPath = file.path + ".sock"
        start.connectivity.enabled = false
        start.targets.browsers.enabled = false
        start.targets.desktop.enabled = false
        start.targets.cli.enabled = false
        try JSONEncoder().encode(start).write(to: file)
        let daemon = GuardDaemon(settings: start, configPath: file.path, dryRun: true, logger: GuardLogger(path: nil))
        daemon.reading = true // Block background polling while the test swaps settings.
        var changed = start
        changed.pinnedProxy = nil
        try JSONEncoder().encode(changed).write(to: file)
        let accepted = daemon.reload()
        #expect(!accepted && daemon.settings.pinnedProxy?.group == "G")
    }

    private func detectedAsClaude(_ arguments: [String]) -> Bool {
        let pid: pid_t = getpid() == 99999 ? 99998 : 99999
        let table = ProcessTable(list: { [pid] }, path: { _ in "/opt/homebrew/bin/node" },
                                 owner: { _ in 501 }, arguments: { _ in arguments })
        return findClaudeCLI(TargetSettings.CLI(), table: table, user: 501).contains(pid)
    }

    @Test("Inline Node code mentioning the package name is never a quit target")
    func nodeEvalIsNotClaude() {
        let argv = ["node", "-e", "const p = '@anthropic-ai/claude-code/cli.js'; setInterval(()=>{}, 2000)"]
        #expect(!detectedAsClaude(argv))
    }

    @Test("Node preload arguments do not hide the entry script")
    func preloadValueIsNotTheMainScript() {
        let argv = ["node", "--require", "./hook.js", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js"]
        #expect(detectedAsClaude(argv))
    }

    @Test("Switching from monitor to enforce restarts the countdown for ordinary failures")
    func actionModeChangeShouldStartCountdown() {
        var planner = ActionPlanner(), action = ActionSettings()
        action.mode = .alertOnly
        let first = planner.next(decision: .pinGroup, immediate: false, verified: false, hasTargets: true,
                                 settings: action, now: 1)
        #expect(first == .alert)
        action.mode = .enforce
        let second = planner.next(decision: .pinGroup, immediate: false, verified: false, hasTargets: true,
                                  settings: action, now: 20)
        #expect(second == .warn(seconds: 10))
    }

    @Test("A direct route takes priority over another domain using the wrong proxy")
    func firstNonDirectFailureDoesNotMaskDirect() {
        let rules = [rule("DomainSuffix", "anthropic.ai", "OTHER"),
                     rule("DomainSuffix", "claude.ai", "DIRECT")] + domainRules
        guard case .misrouted(let target, _) = verdict(rules) else {
            Issue.record("Missed a routing error")
            return
        }
        #expect(leadsToDirect(target, proxies: ["OTHER": ["type": "Vless"]]))
    }
}
