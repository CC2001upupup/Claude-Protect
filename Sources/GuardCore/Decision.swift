import Foundation

struct ProxyEndpoint: Equatable {
    var scheme: String
    var port: Int
    var url: String { "\(scheme)://127.0.0.1:\(port)" }
}
func proxyEndpoint(_ config: [String: Any]) -> ProxyEndpoint? {
    for (key, scheme) in [("mixed-port", "http"), ("port", "http"), ("socks-port", "socks5h")] {
        if let port = config[key] as? Int, (1...65535).contains(port) {
            return ProxyEndpoint(scheme: scheme, port: port)
        }
    }
    return nil
}
struct Snapshot {
    var clashRunning: Bool
    var coreAvailable: Bool
    var directMode: Bool
    var systemProxy: Bool
    var tun: Bool
    var proxy: ProxyEndpoint? = nil
    var proxyMode: String = "rule"
    var tunDevice: String? = nil
    var coreIdentity: CoreIdentity? = nil
    var pinnedIssue: Decision? = nil
    var listenerCheck: ListenerCheck = .unavailable
    /// Why `listenerCheck` has its value.
    var bindingDetail: String? = nil
    var bindingEvidence: BindingTracker.Evidence? = nil
    var pinnedSelection: String? = nil
    var verificationDetail: String? = nil
    var readingTables = false
    var onlyTableDelay = false
    var listenerOwned = false
    var strictRoute = false
    var nodeAlive = false
    var uplink: Uplink = .unknown
    /// The controller socket is missing or refuses connections, as opposed to being slow.
    var controllerRefused = false
    var usedIndividualLookups = false
    var offlineReason: String? = nil
    /// Claude traffic is known to be able to leave directly right now.
    var directHazard = false
    /// Set when the pinned node cannot carry UDP and a later rule would take QUIC.
    var warning: String? = nil

    var pinVerified: Bool {
        pinnedIssue == nil && pinnedSelection != nil && listenerCheck == .verified && !directHazard && warning == nil
    }

    var pinnedCheck: String {
        if let pinnedIssue { return pinnedIssue.rawValue }
        if listenerCheck == .awaiting && pinnedSelection != nil { return ListenerCheck.awaiting.rawValue }
        return pinVerified ? "ok" : "not-verified"
    }
}

enum Decision: String {
    case healthy = "protected"
    case offline = "protected-offline"
    /// Every static check passed; no connection has proved the listener's binding yet.
    case awaiting = "configured-awaiting-connection"
    case clashClosed = "clash-not-running"
    case coreStopped = "proxy-core-unavailable"
    case coreChecking = "proxy-core-checking"
    case direct = "direct-mode"
    case systemOff = "clash-system-proxy-off"
    case allOff = "system-proxy-and-tun-off"
    case tunOff = "tun-off"
    case connectivityChecking = "proxy-connectivity-checking"
    case nodeUnavailable = "proxy-node-unreachable"
    case pinPort = "pinned-port-unavailable-or-wrong-owner"
    case pinBinding = "pinned-listener-binding-invalid"
    case pinGroup = "pinned-selector-invalid"
    case pinRules = "pinned-rules-invalid"
    case pinUnverified = "pinned-proxy-unverified"
    case pinChecking = "pinned-proxy-rechecking"

    var shouldTerminate: Bool {
        switch self {
        case .healthy, .offline, .awaiting, .connectivityChecking, .coreChecking, .pinChecking: return false
        default: return true
        }
    }

    /// No countdown: traffic may already be bypassing the proxy, or the state has
    /// stayed unknown for the whole recheck window, which was the grace period.
    var isImmediate: Bool {
        switch self {
        case .clashClosed, .direct, .tunOff, .allOff, .coreStopped, .pinUnverified, .pinPort: return true
        default: return false
        }
    }

    /// Not verified, but not evidence of recovery either.
    var isRechecking: Bool { self == .coreChecking || self == .pinChecking }

    var explanation: String {
        switch self {
        case .healthy: return "Checks passed and the last connection through the dedicated listener was verified"
        case .offline: return "The node is offline, REJECT is selected, or the host has no external interface. Waiting while local checks continue."
        case .awaiting: return "Configuration checks passed. Waiting for the first connection to verify the dedicated listener"
        case .clashClosed: return "Clash Verge has quit"
        case .coreStopped: return "The Mihomo core is unavailable or its controller remains unresponsive"
        case .coreChecking: return "The Mihomo controller did not respond. Checking again"
        case .direct: return "Clash is in Direct mode"
        case .systemOff: return "The system proxy does not point to Clash"
        case .allOff: return "Both the system proxy and TUN are off"
        case .tunOff: return "TUN is off"
        case .connectivityChecking: return "Checking node connectivity"
        case .nodeUnavailable: return "The proxy node remains unreachable"
        case .pinPort: return "The dedicated proxy port is unavailable or in use by another process"
        case .pinBinding: return "The route or rules for the dedicated listener do not match. Check the Clash extension"
        case .pinGroup: return "The dedicated group contains an unexpected member or selection"
        case .pinRules: return "The rules or observed route for Claude traffic do not match the dedicated group"
        case .pinUnverified: return "Guard still cannot verify the dedicated proxy"
        case .pinChecking: return "Guard cannot verify the dedicated proxy yet. Checking again"
        }
    }
}

func decide(_ s: Snapshot, policy: Policy) -> Decision {
    if !s.clashRunning { return .clashClosed }
    if s.directMode { return .direct }
    // A failed secondary query must never hide an explicit TUN shutdown.
    if policy == .tun && s.coreAvailable && !s.tun { return .tunOff }
    if let problem = s.pinnedIssue { return problem }
    if !s.coreAvailable { return .coreStopped }
    // Nothing proves the binding yet, so this must never read as protected.
    let passed = s.listenerCheck == .awaiting ? Decision.awaiting : .healthy
    switch policy {
    case .system: return s.systemProxy ? passed : .systemOff
    case .either: return s.systemProxy || s.tun ? passed : .allOff
    case .tun: return s.tun ? passed : .tunOff
    }
}

// Only inconclusive readings enter this window. A full verification resets it.
// Count completed polls, not individual requests or the fast in-poll retry.
struct PinRecheck {
    var minimumSeconds = 30.0
    var minimumPolls = 3
    private(set) var since: Double?
    private(set) var polls = 0

    init(minimumSeconds: Double = 30, minimumPolls: Int = 3) {
        self.minimumSeconds = minimumSeconds
        self.minimumPolls = minimumPolls
    }

    mutating func next(now: Double, reading: Bool = false) -> Decision {
        if since == nil { since = now }
        if reading { return .pinChecking }
        polls += 1
        let elapsed = now - (since ?? now)
        return polls >= minimumPolls && elapsed >= minimumSeconds ? .pinUnverified : .pinChecking
    }
}

struct LocalCoreCheck {
    private(set) var graceSeconds: Double
    private(set) var baseline: VerifiedTUN?
    private var inconclusiveSince: Double?
    private(set) var recheck: PinRecheck
    private var thresholds: Thresholds
    private var validatedPeer: CoreIdentity?

    init(thresholds: Thresholds = Thresholds()) {
        self.thresholds = thresholds
        graceSeconds = thresholds.coreGraceSeconds
        recheck = PinRecheck(minimumSeconds: thresholds.recheckSeconds, minimumPolls: thresholds.recheckPolls)
    }

    /// Applies reloaded thresholds without losing the verified TUN baseline.
    mutating func update(thresholds: Thresholds) {
        guard thresholds != self.thresholds else { return }
        var replacement = LocalCoreCheck(thresholds: thresholds)
        replacement.baseline = baseline
        replacement.inconclusiveSince = inconclusiveSince
        self = replacement
    }

    mutating func decision(for sample: Snapshot, policy: Policy, now: Double,
                           verified: VerifiedTUN?, evidence: TUNEvidence) -> Decision {
        let raw = decide(sample, policy: policy)
        if raw == .healthy || raw == .awaiting {
            validatedPeer = sample.pinnedSelection == nil ? nil : sample.coreIdentity
        } else if raw != .pinUnverified && raw != .coreStopped {
            validatedPeer = nil
        }
        if policy == .tun, !sample.coreAvailable, raw == .pinPort, evidence == .tunnelDown || evidence == .coreDown {
            self = LocalCoreCheck(thresholds: thresholds)
            return evidence == .tunnelDown ? .tunOff : .coreStopped
        }
        // Changing from an incomplete pin check to a stalled /configs request
        // does not constitute a recovery or restart the recheck clock.
        if raw == .pinUnverified || (raw == .coreStopped && recheck.since != nil) {
            if evidence == .tunnelDown || evidence == .coreDown {
                self = LocalCoreCheck(thresholds: thresholds)
                return evidence == .tunnelDown ? .tunOff : .coreStopped
            }
            // A genuinely disconnected host can wait. Node telemetry or an old
            // route alone must never grant the exception.
            if policy == .tun, raw == .pinUnverified, sample.uplink == .absent,
               sample.tun, sample.strictRoute, sample.proxyMode == "rule",
               sample.listenerOwned, sample.pinnedSelection != nil,
               !sample.directHazard, sample.warning == nil,
               let peer = sample.coreIdentity, peer == validatedPeer, peer == baseline?.core,
               sample.tunDevice == baseline?.device, sample.onlyTableDelay {
                return .offline
            }
            if baseline == nil { baseline = verified }
            return recheck.next(now: now, reading: sample.readingTables)
        }
        recheck = LocalCoreCheck(thresholds: thresholds).recheck
        guard raw == .coreStopped && policy == .tun else {
            inconclusiveSince = nil
            baseline = raw == .healthy || raw == .awaiting ? verified : nil
            // Connectivity is a liveness signal, never a substitute for validation.
            // Do not carry an offline result into a later unverified poll.
            if raw == .healthy, policy == .tun, sample.pinnedSelection != nil, sample.offlineReason != nil {
                return .offline
            }
            return raw
        }
        guard baseline != nil else { return .coreStopped }
        switch evidence {
        case .tunnelDown, .coreDown:
            baseline = nil
            return evidence == .tunnelDown ? .tunOff : .coreStopped
        case .active, .inconclusive:
            // A live process and route do not show where a stalled core sends traffic.
            let began = inconclusiveSince ?? now
            inconclusiveSince = began
            return now - began < graceSeconds ? .coreChecking : .coreStopped
        }
    }
}
