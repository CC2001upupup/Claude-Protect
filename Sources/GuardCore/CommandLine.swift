import AppKit
import Foundation

let guardVersion = "2.1.0-rc.1"

public enum GuardCLI {
    static let usage = """
    Usage: claude-proxy-guard --config PATH [OPTIONS]
      --status                 Print one JSON snapshot without taking action
      --dry-run                Monitor continuously and print proposed actions to stdout
      --validate-config        Validate the configuration and exit
      --print-merged-settings  Print the configuration with missing defaults filled in
      --self-test              Run the built-in tests
      --version                Print the version
    """

    public static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        var configPath: String?
        var options = Set<String>()
        var index = 0
        while index < args.count {
            let argument = args[index]
            if argument == "--config" {
                guard args.indices.contains(index + 1) else { fail("--config requires a path") }
                configPath = args[index + 1]
                index += 2
                continue
            }
            // A mistyped --dry-run must never start a guard that enforces.
            guard ["--status", "--dry-run", "--validate-config", "--print-merged-settings", "--self-test", "--version", "--help"]
                .contains(argument) else { fail("Unknown argument \(argument)\n\(usage)") }
            options.insert(argument)
            index += 1
        }
        if options.contains("--help") { print(usage); exit(0) }
        if options.contains("--version") { print("Claude-Guard \(guardVersion)"); exit(0) }
        if options.contains("--self-test") { exit(SelfTest.run() ? 0 : 1) }
        guard let configPath else { fail("Specify the path to settings.json with --config") }
        let settings: Settings
        do { settings = try Settings.load(path: configPath) } catch { fail("Invalid configuration. \(error)") }
        if options.contains("--validate-config") { print("Configuration is valid"); exit(0) }
        if options.contains("--print-merged-settings") {
            guard let data = FileManager.default.contents(atPath: configPath),
                  let merged = try? mergedSettings(data) else { fail("Could not merge the settings") }
            print(String(decoding: merged, as: UTF8.self))
            exit(0)
        }
        if options.contains("--status") {
            print(statusReport(settings: settings, configPath: configPath))
            exit(0)
        }
        let dryRun = options.contains("--dry-run")
        let logPath = dryRun ? nil : logFilePath(configPath)
        GuardDaemon(settings: settings, configPath: configPath, dryRun: dryRun,
                    logger: GuardLogger(path: logPath, limits: settings.log)).start()
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}

/// The log lives beside the configuration file.
func logFilePath(_ configPath: String) -> String {
    ((configPath as NSString).deletingLastPathComponent as NSString).appendingPathComponent("guard.log")
}

/// Adds options that an older file lacks; existing values always win. Built-in
/// lists stay out of the file, so later versions can still extend them.
func mergedSettings(_ data: Data) throws -> Data {
    let settings = try Settings.parse(data)
    guard let original = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let complete = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any]
    else { throw ConfigurationError("settings.json must contain a JSON object") }
    let builtInLists: Set<String> = ["protectedDomains", "pathPatterns", "nodeScriptMarkers"]
    func merge(_ old: [String: Any], _ new: [String: Any]) -> [String: Any] {
        var result = old
        for (key, value) in new {
            if let nested = value as? [String: Any] {
                result[key] = merge(old[key] as? [String: Any] ?? [:], nested)
            } else if old[key] == nil, !builtInLists.contains(key), !(key == "allowedNodeTypes" && old["nodeType"] != nil) {
                result[key] = value
            }
        }
        return result
    }
    return try JSONSerialization.data(withJSONObject: merge(original, complete), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
}

func timestamp(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

/// The dedicated port, whose listener is bound to the group in every mode.
func pinnedPortStatus(_ s: Snapshot, pin: PinnedProxy) -> [String: Any] {
    var status: [String: Any] = [
        "port": pin.port, "binding": s.listenerCheck.statusName, "ownerPID": 0, "ownedByCore": false
    ]
    if let core = s.coreIdentity, ownsListener(port: pin.port, corePID: core.pid) == true {
        status["ownerPID"] = Int(core.pid)
        status["ownedByCore"] = true
    }
    status["detail"] = s.bindingDetail
    if let evidence = s.bindingEvidence {
        status["lastObservedAt"] = timestamp(evidence.observedAt)
        status["observedSelection"] = evidence.selection
        status["note"] = "Binding was verified on the last observed connection. An undetected hot reload in the same core process can invalidate that evidence."
    } else if s.listenerCheck == .awaiting {
        status["note"] = "Static checks and port ownership passed. A connection through the dedicated listener is still needed to verify its binding. This command sees only current connections. Check the daemon log for earlier observations."
    }
    return status
}

/// Only connections entering through TUN or the general port depend on the rules.
func systemPathStatus(_ s: Snapshot, settings: Settings) -> [String: Any] {
    let rulesProblem = [.pinRules, .pinGroup, .pinUnverified].contains(s.pinnedIssue)
    let checked = s.coreAvailable && !s.directMode && s.proxyMode == "rule" && s.pinnedSelection != nil
    return [
        "mode": s.coreAvailable ? (s.directMode ? "direct" : s.proxyMode) : "unknown",
        "tun": s.tun, "tunDevice": s.tunDevice ?? "", "systemProxy": s.systemProxy,
        "rules": rulesProblem ? (s.pinnedIssue == .pinUnverified ? "unknown" : "invalid") : (checked ? "static-check-passed" : "not-checked"),
        "guarantee": "monitored-only-no-preblock",
        "note": "Guard can quit Claude only after detecting a problem. It only warns for browsers. In Direct or Global mode, system proxy or TUN traffic may bypass the dedicated group."
    ]
}

func statusReport(settings: Settings, configPath: String?) -> String {
    let monitor = ApplicationProcessMonitor(expectedPaths: applicationExecutablePaths(bundleID: clashID))
    let targets = RunningTargets.scan(settings.targets)
    let patterns = claudePathPatterns(settings.targets)
    let first = readConnections(settings: settings, claudePatterns: patterns)
    let paths = targets.executablePaths + Array(first?.browserPaths ?? [])
    let processes = ClaudeProcessProfile.make(targets: settings.targets, running: paths)
    var s = Inspector().checkedSnapshot(settings: settings, clashRunning: monitor.isRunning(), processes: processes, checkPin: true)
    if first?.unsafeBrowsers.isEmpty == false && s.pinnedIssue == nil && s.pinnedSelection != nil {
        s.pinnedIssue = .pinRules
        s.verificationDetail = "browser:unverified-or-unpinned-chain"
    }
    let base = decide(s, policy: settings.policy)
    var traffic = ClaudeTrafficTracker()
    traffic.observe(first?.claude, now: uptimeSeconds())
    let canProbe = base == .healthy && s.offlineReason == nil && s.pinVerified && settings.connectivity.enabled
    let probe = canProbe ? probeConnectivity(endpoint: s.proxy, options: settings.connectivity) : nil
    let assessment = probe?.reachable == false ? confirmClaudeNodes(settings: settings, connections: first?.claude, mode: s.proxyMode) : nil
    if settings.connectivity.enabled {
        traffic.observe(readConnections(settings: settings, claudePatterns: patterns)?.claude, now: uptimeSeconds())
    }
    let recentReceive = traffic.receivedRecently(now: uptimeSeconds(), grace: settings.connectivity.trafficGraceSeconds)
    let connected = probe?.reachable == true || assessment?.verdict == .reachable || recentReceive
    // A standalone status sample cannot satisfy the runtime count/time window.
    var decision = base == .healthy && settings.connectivity.enabled && !connected ? Decision.connectivityChecking : base
    // One sample cannot establish that an unknown state has lasted too long.
    if base == .pinUnverified { decision = .pinChecking }
    if base == .healthy && settings.policy == .tun && s.pinnedSelection != nil && s.offlineReason != nil {
        decision = .offline
    }
    var report: [String: Any] = [
        "version": guardVersion, "policy": settings.policy.rawValue,
        "decision": decision.rawValue, "localDecision": base.rawValue, "explanation": decision.explanation,
        "actionMode": settings.action.mode.rawValue, "countdownSeconds": settings.action.countdownSeconds,
        "reopenAfterProtection": settings.reopenAfterProtection,
        "strictRoute": s.strictRoute, "nodeReportedAlive": s.nodeAlive,
        "immediateHazard": decision.shouldTerminate && (decision.isImmediate || s.directHazard),
        "clashRunning": s.clashRunning, "clashPID": monitor.processIdentifier ?? 0, "clashDetection": "kernel-executable-path",
        "coreAvailable": s.coreAvailable, "corePeerPID": s.coreIdentity?.pid ?? 0,
        "directMode": s.directMode, "systemProxy": s.systemProxy, "tun": s.tun, "tunDevice": s.tunDevice ?? "",
        "claudeRunning": !NSRunningApplication.runningApplications(withBundleIdentifier: claudeID).isEmpty,
        "claudeCLIProcesses": targets.cli.map { Int($0.pid) },
        "browsersUsingClaude": first?.browsers.sorted() ?? [],
        "browsersOutsidePin": first?.unsafeBrowsers.sorted() ?? [],
        "targets": ["desktop": settings.targets.desktop.enabled, "cli": settings.targets.cli.enabled,
                    "browsers": settings.targets.browsers.enabled],
        "protectedDomains": settings.protectedDomains,
        "connectivityEnabled": settings.connectivity.enabled,
        "failureThreshold": settings.connectivity.failureThreshold,
        "minimumConfirmedFailureSeconds": settings.connectivity.minimumFailureSeconds,
        "recentClaudeReceive": recentReceive,
        "nodeConfirmation": assessment?.verdict.rawValue ?? (probe?.reachable == true ? "not-needed" : "not-sampled"),
        "connectivitySampleOnly": true
    ]
    report["logFile"] = configPath.map(logFilePath)
    report["verificationDetail"] = s.verificationDetail
    report["warning"] = s.warning
    report["offlineReason"] = s.offlineReason
    if let pin = settings.pinnedProxy {
        report["individualProxyLookups"] = s.usedIndividualLookups
        report["recheckMinimumSeconds"] = settings.thresholds.recheckSeconds
        report["recheckMinimumPolls"] = settings.thresholds.recheckPolls
        report["listenerCheck"] = s.listenerCheck.rawValue
        report["pinnedPort"] = pin.port
        report["pinnedGroup"] = pin.group
        report["pinnedSelection"] = s.pinnedSelection ?? "not-verified"
        report["pinnedCheck"] = s.pinnedCheck
        report["pinnedPortStatus"] = pinnedPortStatus(s, pin: pin)
    }
    report["systemPathStatus"] = systemPathStatus(s, settings: settings)
    report["browserStatus"] = [
        "enabled": settings.targets.browsers.enabled, "action": "notice-only",
        "usingClaude": first?.browsers.sorted() ?? [], "outsidePin": first?.unsafeBrowsers.sorted() ?? [],
        "observed": first != nil
    ] as [String: Any]
    report["actionPolicy"] = [
        "mode": settings.action.mode.rawValue, "countdownSeconds": settings.action.countdownSeconds,
        "cliKillGraceSeconds": settings.action.cliKillGraceSeconds
    ] as [String: Any]
    if let probe {
        report["proxyReachable"] = connected
        report["websiteReachable"] = probe.reachable
        report["probeResults"] = probe.outcomes.map { ["host": $0.host, "curlExit": $0.exitCode, "httpStatus": $0.httpStatus] as [String: Any] }
    }
    guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
    else { return "{}" }
    return String(decoding: data, as: UTF8.self)
}
