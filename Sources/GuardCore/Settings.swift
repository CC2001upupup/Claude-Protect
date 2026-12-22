import Foundation

/// The only list of Claude domains in the project. Rule verification, traffic
/// attribution and browser detection all read `Settings.protectedDomains`.
let defaultProtectedDomains = [
    "claude.ai", "claude.com", "anthropic.com", "anthropic.ai",
    "claudeusercontent.com", "claudemcpcontent.com", "claudemcpclient.com",
    "claude.app", "claude.dev", "clau.de"
]

func isProtectedHost(_ host: String, domains: [String]) -> Bool {
    let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    return domains.contains { host == $0 || host.hasSuffix("." + $0) }
}

struct ConfigurationError: Error, CustomStringConvertible, Equatable {
    let description: String
    init(_ description: String) { self.description = description }
}

private func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw ConfigurationError(message) }
}

enum Policy: String, Codable { case system, either, tun }

struct ConnectivitySettings: Codable {
    var enabled = true
    var urls = ["https://claude.ai/", "https://api.anthropic.com/"]
    var intervalSeconds = 5.0
    var timeoutSeconds = 8.0
    var failureThreshold = 3
    var minimumFailureSeconds = 30.0
    var trafficGraceSeconds = 30.0
    var confirmationTimeoutSeconds = 8.0
    var confirmationURLs = ["https://www.gstatic.com/generate_204", "https://cp.cloudflare.com/generate_204"]

    init() {}
    enum CodingKeys: String, CodingKey {
        case enabled, urls, intervalSeconds, timeoutSeconds, failureThreshold
        case minimumFailureSeconds, trafficGraceSeconds, confirmationTimeoutSeconds, confirmationURLs
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        urls = try c.decodeIfPresent([String].self, forKey: .urls) ?? urls
        intervalSeconds = try c.decodeIfPresent(Double.self, forKey: .intervalSeconds) ?? intervalSeconds
        timeoutSeconds = try c.decodeIfPresent(Double.self, forKey: .timeoutSeconds) ?? timeoutSeconds
        failureThreshold = try c.decodeIfPresent(Int.self, forKey: .failureThreshold) ?? failureThreshold
        minimumFailureSeconds = try c.decodeIfPresent(Double.self, forKey: .minimumFailureSeconds) ?? minimumFailureSeconds
        trafficGraceSeconds = try c.decodeIfPresent(Double.self, forKey: .trafficGraceSeconds) ?? trafficGraceSeconds
        confirmationTimeoutSeconds = try c.decodeIfPresent(Double.self, forKey: .confirmationTimeoutSeconds) ?? confirmationTimeoutSeconds
        confirmationURLs = try c.decodeIfPresent([String].self, forKey: .confirmationURLs) ?? confirmationURLs
    }

    var isValid: Bool {
        (1...4).contains(urls.count) && (2...30).contains(intervalSeconds) &&
        (1...15).contains(timeoutSeconds) && (2...10).contains(failureThreshold) &&
        (2...300).contains(minimumFailureSeconds) && (2...120).contains(trafficGraceSeconds) &&
        (1...15).contains(confirmationTimeoutSeconds) && (2...4).contains(confirmationURLs.count) &&
        Set(confirmationURLs.compactMap { URL(string: $0)?.host }).count >= 2 &&
        (urls + confirmationURLs).allSatisfy {
            guard let url = URL(string: $0) else { return false }
            return url.scheme == "https" && url.host != nil && url.user == nil && url.password == nil
        }
    }
}

enum GroupType: String, Codable { case selector = "Selector", urlTest = "URLTest", fallback = "Fallback" }

/// Node types as Mihomo's controller names them. Direct, Reject, Pass, Dns and
/// nested groups are deliberately absent: they can never be a protected exit.
let supportedNodeTypes: Set<String> = [
    "Vless", "Vmess", "Trojan", "Shadowsocks", "ShadowsocksR", "Hysteria", "Hysteria2",
    "Tuic", "WireGuard", "AnyTLS", "Snell", "Ssh", "Mieru"
]

struct PinnedProxy: Codable, Equatable {
    var port: Int
    var group: String
    var allowedNodes: [String]
    var allowedNodeTypes: [String] = ["Vless"]
    var allowedGroupTypes: [GroupType] = [.selector]
    var allowDialerProxy = false

    enum CodingKeys: String, CodingKey {
        case port, group, allowedNodes, nodeType, allowedNodeTypes, allowedGroupTypes, allowDialerProxy
    }

    init(port: Int, group: String, allowedNodes: [String], allowedNodeTypes: [String] = ["Vless"],
         allowedGroupTypes: [GroupType] = [.selector], allowDialerProxy: Bool = false) {
        self.port = port
        self.group = group
        self.allowedNodes = allowedNodes
        self.allowedNodeTypes = allowedNodeTypes
        self.allowedGroupTypes = allowedGroupTypes
        self.allowDialerProxy = allowDialerProxy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        port = try c.decode(Int.self, forKey: .port)
        group = try c.decode(String.self, forKey: .group)
        allowedNodes = try c.decode([String].self, forKey: .allowedNodes)
        // 1.2.0 files have a single `nodeType`; it seeds the list when present.
        let legacy = try c.decodeIfPresent(String.self, forKey: .nodeType)
        allowedNodeTypes = try c.decodeIfPresent([String].self, forKey: .allowedNodeTypes) ?? legacy.map { [$0] } ?? allowedNodeTypes
        allowedGroupTypes = try c.decodeIfPresent([GroupType].self, forKey: .allowedGroupTypes) ?? allowedGroupTypes
        allowDialerProxy = try c.decodeIfPresent(Bool.self, forKey: .allowDialerProxy) ?? allowDialerProxy
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(port, forKey: .port)
        try c.encode(group, forKey: .group)
        try c.encode(allowedNodes, forKey: .allowedNodes)
        try c.encode(allowedNodeTypes, forKey: .allowedNodeTypes)
        try c.encode(allowedGroupTypes, forKey: .allowedGroupTypes)
        try c.encode(allowDialerProxy, forKey: .allowDialerProxy)
    }

    func validate() throws {
        try require((1...65535).contains(port), "pinnedProxy.port must be between 1 and 65535")
        try require(!group.isEmpty && !["DIRECT", "REJECT", "REJECT-DROP", "PASS", "GLOBAL"].contains(group),
                    "pinnedProxy.group must name the dedicated proxy group")
        try require(!allowedNodes.isEmpty && allowedNodes.allSatisfy { !$0.isEmpty && $0 != "DIRECT" },
                    "pinnedProxy.allowedNodes must contain at least one node and must exclude DIRECT")
        try require(!allowedNodeTypes.isEmpty, "pinnedProxy.allowedNodeTypes cannot be empty")
        for type in allowedNodeTypes {
            try require(supportedNodeTypes.contains(type),
                        "pinnedProxy.allowedNodeTypes does not support \(type). Choose from \(supportedNodeTypes.sorted().joined(separator: ", "))")
        }
        try require(!allowedGroupTypes.isEmpty, "pinnedProxy.allowedGroupTypes cannot be empty")
    }
}

struct Thresholds: Codable, Equatable {
    var recheckSeconds = 30.0
    var recheckPolls = 3
    var coreGraceSeconds = 45.0
    var listenerRecheckSeconds = 1.0

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recheckSeconds = try c.decodeIfPresent(Double.self, forKey: .recheckSeconds) ?? recheckSeconds
        recheckPolls = try c.decodeIfPresent(Int.self, forKey: .recheckPolls) ?? recheckPolls
        coreGraceSeconds = try c.decodeIfPresent(Double.self, forKey: .coreGraceSeconds) ?? coreGraceSeconds
        listenerRecheckSeconds = try c.decodeIfPresent(Double.self, forKey: .listenerRecheckSeconds) ?? listenerRecheckSeconds
    }

    func validate() throws {
        try require((5...300).contains(recheckSeconds), "thresholds.recheckSeconds must be between 5 and 300")
        try require((2...60).contains(recheckPolls), "thresholds.recheckPolls must be between 2 and 60")
        try require((5...300).contains(coreGraceSeconds), "thresholds.coreGraceSeconds must be between 5 and 300")
        try require((1...60).contains(listenerRecheckSeconds), "thresholds.listenerRecheckSeconds must be between 1 and 60")
    }
}

enum ActionMode: String, Codable { case enforce, alertOnly = "alert-only" }

struct ActionSettings: Codable {
    /// A file without this key, such as one from 1.2.0, keeps quitting Claude.
    var mode: ActionMode = .enforce
    var countdownSeconds = 10.0
    var notifications = true
    var reminderSeconds = 60.0
    var cliKillGraceSeconds = 3.0

    init(mode: ActionMode = .enforce) { self.mode = mode }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(ActionMode.self, forKey: .mode) ?? mode
        countdownSeconds = try c.decodeIfPresent(Double.self, forKey: .countdownSeconds) ?? countdownSeconds
        notifications = try c.decodeIfPresent(Bool.self, forKey: .notifications) ?? notifications
        reminderSeconds = try c.decodeIfPresent(Double.self, forKey: .reminderSeconds) ?? reminderSeconds
        cliKillGraceSeconds = try c.decodeIfPresent(Double.self, forKey: .cliKillGraceSeconds) ?? cliKillGraceSeconds
    }

    func validate() throws {
        try require((0...120).contains(countdownSeconds), "action.countdownSeconds must be between 0 and 120")
        try require((10...3600).contains(reminderSeconds), "action.reminderSeconds must be between 10 and 3600")
        try require((0.5...30).contains(cliKillGraceSeconds), "action.cliKillGraceSeconds must be between 0.5 and 30")
    }
}

struct TargetSettings: Codable {
    struct Desktop: Codable {
        var enabled = true
        init() {}
        init(from decoder: Decoder) throws {
            enabled = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        }
    }
    struct CLI: Codable {
        var enabled = true
        /// Glob patterns over the kernel's executable path; `*` also crosses `/`.
        var pathPatterns = [
            "~/.local/bin/claude",
            "~/.local/share/claude/versions/*",
            "/opt/homebrew/bin/claude",
            "/opt/homebrew/Caskroom/claude-code*/claude",
            "/usr/local/bin/claude",
            "/usr/local/Caskroom/claude-code*/claude",
            "~/Library/Application Support/Claude/claude-code*/claude"
        ]
        /// A `node` process is Claude Code only if its entry script ends in one of these paths.
        var nodeScriptMarkers = ["@anthropic-ai/claude-code/cli.js"]
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
            pathPatterns = try c.decodeIfPresent([String].self, forKey: .pathPatterns) ?? pathPatterns
            nodeScriptMarkers = try c.decodeIfPresent([String].self, forKey: .nodeScriptMarkers) ?? nodeScriptMarkers
        }
    }
    struct Browsers: Codable {
        var enabled = true
        var pathPatterns = [
            "*/Safari.app/*", "*/com.apple.WebKit.Networking*", "*/Google Chrome*.app/*", "*/Chromium.app/*",
            "*/Microsoft Edge*.app/*", "*/Firefox*.app/*", "*/Arc.app/*", "*/Brave Browser*.app/*",
            "*/Vivaldi.app/*", "*/Opera*.app/*", "*/Dia.app/*", "*/Zen*.app/*",
            "*/AdsPower Global.app/*", "*/SunBrowser.app/*"
        ]
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
            pathPatterns = try c.decodeIfPresent([String].self, forKey: .pathPatterns) ?? pathPatterns
        }
    }
    var desktop = Desktop()
    var cli = CLI()
    var browsers = Browsers()

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        desktop = try c.decodeIfPresent(Desktop.self, forKey: .desktop) ?? desktop
        cli = try c.decodeIfPresent(CLI.self, forKey: .cli) ?? cli
        browsers = try c.decodeIfPresent(Browsers.self, forKey: .browsers) ?? browsers
    }

    func validate() throws {
        // CLI matches receive signals, so a pattern must name a specific absolute
        // location: `*`, `/usr/*` or `~/*` could match unrelated programs.
        for pattern in cli.pathPatterns {
            try require(pattern.hasPrefix("/") || pattern.hasPrefix("~/"), "targets.cli.pathPatterns requires an absolute path or a path starting with ~/. Check \(pattern)")
            try require(pattern.lowercased().contains("claude"), "Each targets.cli.pathPatterns entry must contain claude to avoid matching unrelated programs. Check \(pattern)")
        }
        try require(cli.nodeScriptMarkers.allSatisfy { $0.lowercased().contains("claude") },
                    "Each targets.cli.nodeScriptMarkers entry must contain claude")
        try require(!cli.enabled || !(cli.pathPatterns.isEmpty && cli.nodeScriptMarkers.isEmpty), "targets.cli is enabled but has no matching criteria")
        try require(browsers.pathPatterns.allSatisfy { !$0.isEmpty }, "targets.browsers.pathPatterns cannot contain empty strings")
    }
}

struct LogSettings: Codable {
    var maxBytes = 5 * 1024 * 1024
    var keepFiles = 3
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        maxBytes = try c.decodeIfPresent(Int.self, forKey: .maxBytes) ?? maxBytes
        keepFiles = try c.decodeIfPresent(Int.self, forKey: .keepFiles) ?? keepFiles
    }
    func validate() throws {
        try require((65_536...104_857_600).contains(maxBytes), "log.maxBytes must be between 65536 and 104857600")
        try require((1...9).contains(keepFiles), "log.keepFiles must be between 1 and 9")
    }
}

struct Settings: Codable {
    var policy: Policy = .tun
    var reopenAfterProtection = false
    var socketPath = "auto"
    var protectedDomains = defaultProtectedDomains
    var connectivity = ConnectivitySettings()
    var pinnedProxy: PinnedProxy?
    var thresholds = Thresholds()
    var action = ActionSettings()
    var targets = TargetSettings()
    var log = LogSettings()

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        policy = try c.decodeIfPresent(Policy.self, forKey: .policy) ?? policy
        reopenAfterProtection = try c.decodeIfPresent(Bool.self, forKey: .reopenAfterProtection) ?? false
        socketPath = try c.decodeIfPresent(String.self, forKey: .socketPath) ?? socketPath
        protectedDomains = try c.decodeIfPresent([String].self, forKey: .protectedDomains)?.map { $0.lowercased() } ?? protectedDomains
        connectivity = try c.decodeIfPresent(ConnectivitySettings.self, forKey: .connectivity) ?? connectivity
        pinnedProxy = try c.decodeIfPresent(PinnedProxy.self, forKey: .pinnedProxy)
        thresholds = try c.decodeIfPresent(Thresholds.self, forKey: .thresholds) ?? thresholds
        action = try c.decodeIfPresent(ActionSettings.self, forKey: .action) ?? action
        targets = try c.decodeIfPresent(TargetSettings.self, forKey: .targets) ?? targets
        // Legacy Desktop-only 1.2.2 files predate the CLI target switch.
        if reopenAfterProtection && !c.contains(.targets) { targets.cli.enabled = false }
        log = try c.decodeIfPresent(LogSettings.self, forKey: .log) ?? log
    }

    func validate() throws {
        try require(socketPath == "auto" || socketPath.hasPrefix("/"), "socketPath must be auto or an absolute path")
        try require((1...64).contains(protectedDomains.count) && Set(protectedDomains).count == protectedDomains.count,
                    "protectedDomains must contain 1 to 64 unique domains")
        for domain in protectedDomains {
            try require(domain.range(of: "^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z0-9-]{2,}$", options: .regularExpression) != nil,
                        "Invalid domain in protectedDomains — \(domain)")
        }
        try require(connectivity.isValid, "Invalid connectivity settings")
        guard let pinnedProxy else { throw ConfigurationError("Guard needs a valid pinnedProxy to verify the dedicated listener and proxy group") }
        try pinnedProxy.validate()
        try thresholds.validate()
        try action.validate()
        try targets.validate()
        try log.validate()
    }

    static func parse(_ data: Data) throws -> Settings {
        let settings: Settings
        do { settings = try JSONDecoder().decode(Settings.self, from: data) }
        catch let error as DecodingError { throw ConfigurationError("Could not parse settings.json. \(describe(error))") }
        try settings.validate()
        return settings
    }

    static func load(path: String) throws -> Settings {
        guard let data = FileManager.default.contents(atPath: path) else { throw ConfigurationError("Could not read \(path)") }
        return try parse(data)
    }

    private static func describe(_ error: DecodingError) -> String {
        func place(_ context: DecodingError.Context) -> String {
            context.codingPath.map(\.stringValue).joined(separator: ".")
        }
        switch error {
        case .keyNotFound(let key, let context): return "Missing field \((context.codingPath + [key]).map(\.stringValue).joined(separator: "."))"
        case .typeMismatch(_, let context), .valueNotFound(_, let context): return "Incorrect type for \(place(context))"
        case .dataCorrupted(let context): return context.codingPath.isEmpty ? "Invalid JSON" : "Invalid value for \(place(context))"
        @unknown default: return "Invalid format"
        }
    }

    /// "auto" is resolved on each use, so a relocated controller socket is picked up.
    var resolvedSocketPath: String {
        guard socketPath == "auto" else { return socketPath }
        let temporary = NSTemporaryDirectory()
        let candidates = ["/var/run/clash-verge-service/users/\(getuid())/verge-mihomo.sock",
                          (temporary as NSString).appendingPathComponent("verge-mihomo.sock"),
                          "/tmp/verge/verge-mihomo.sock"]
        return candidates.first { FileManager.default.fileExists(atPath: $0) } ?? candidates[0]
    }
}
