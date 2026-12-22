import AppKit
import Foundation

protocol DesktopTicket {
    var url: URL { get }
    var terminated: Bool { get }
    func matches(_ identifier: String) -> Bool
}

/// An in-memory, single-use recovery request. The process must actually
/// terminate, and an app update or replacement invalidates the request.
struct DesktopExit: DesktopTicket {
    let app: NSRunningApplication
    var terminated: Bool { app.isTerminated }
    let url: URL
    private let executable: URL
    private let fileID: UInt64

    init?(_ app: NSRunningApplication) {
        guard let url = app.bundleURL, let path = app.executableURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: path.path),
              let number = attrs[.systemFileNumber] as? NSNumber else { return nil }
        self.app = app
        self.url = url.resolvingSymlinksInPath()
        executable = path.resolvingSymlinksInPath()
        fileID = number.uint64Value
    }

    func matches(_ identifier: String) -> Bool {
        guard let bundle = Bundle(url: url), bundle.bundleIdentifier == identifier,
              bundle.executableURL?.resolvingSymlinksInPath() == executable,
              let attrs = try? FileManager.default.attributesOfItem(atPath: executable.path),
              let number = attrs[.systemFileNumber] as? NSNumber else { return false }
        return fileID == number.uint64Value
    }
}

/// A Desktop session may only use the system proxy. Waiting for a connection
/// made by a closed app would prevent recovery forever. Awaiting is eligible
/// only after static checks pass and no binding incident remains unresolved.
struct RecoveryWindow {
    private var core: CoreIdentity?
    private var node: String?
    private var device: String?
    private var since = 0.0
    private var lastGood = 0.0
    private var successes = 0

    mutating func ready(_ s: Snapshot, decision: Decision, evidence: TUNEvidence,
                        settings: Settings, bindingIncident: Bool, now: Double) -> Bool {
        // Pending reads neither authorize a launch nor break a stable series
        // when every fast check still passes. Count only completed samples.
        if successes > 0, now - lastGood <= 3, decision == .pinChecking,
           s.readingTables, s.onlyTableDelay, s.pinnedIssue == .pinUnverified,
           s.verificationDetail?.hasSuffix(":pending") == true, !bindingIncident,
           s.clashRunning, s.coreAvailable, s.listenerOwned, !s.directHazard,
           s.systemProxy, s.strictRoute, s.tun, s.proxyMode == "rule", !s.directMode,
           s.uplink == .present, s.nodeAlive, s.warning == nil,
           core == s.coreIdentity, node == s.pinnedSelection, device == s.tunDevice {
            return false
        }
        guard settings.canReopenDesktop, let pin = settings.pinnedProxy,
              decision == .healthy || decision == .awaiting,
              s.clashRunning, s.coreAvailable, s.proxyMode == "rule", !s.directMode,
              s.systemProxy, s.tun, s.strictRoute, evidence == .active, s.uplink == .present,
              s.listenerOwned, !bindingIncident, !s.directHazard, s.pinnedIssue == nil,
              s.listenerCheck == .verified || s.listenerCheck == .awaiting,
              s.warning == nil, !s.readingTables, s.offlineReason == nil, s.nodeAlive,
              let peer = s.coreIdentity, let selection = s.pinnedSelection,
              pin.allowedNodes.contains(selection), selection != "REJECT" else {
            successes = 0
            return false
        }
        if successes == 0 || peer != core || selection != node || device != s.tunDevice || now - lastGood > 3 {
            core = peer
            node = selection
            device = s.tunDevice
            since = now
            successes = 0
        }
        lastGood = now
        successes += 1
        return successes >= 3 && now - since >= 5
    }
}

extension Settings {
    var canReopenDesktop: Bool {
        reopenAfterProtection && action.mode == .enforce && targets.desktop.enabled &&
            policy == .tun && pinnedProxy != nil
    }
}

final class DesktopRecovery {
    typealias Launcher = (URL, @escaping (String) -> Void) -> Void
    private let clock: () -> Double
    private let running: () -> Bool
    private let launch: Launcher
    private var pending: (any DesktopTicket)?
    private var window = RecoveryWindow()
    private var lastLaunch: Double?
    var waiting: Bool { pending != nil }

    init(clock: @escaping () -> Double = uptimeSeconds,
         running: @escaping () -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: claudeID).isEmpty },
         launch: @escaping Launcher = DesktopRecovery.open) {
        self.clock = clock
        self.running = running
        self.launch = launch
    }

    func arm(_ ticket: any DesktopTicket) {
        guard pending == nil else { return }
        pending = ticket
        resetWindow()
    }

    func resetWindow() { window = RecoveryWindow() }

    func cancel() {
        pending = nil
        resetWindow()
    }

    func observe(_ s: Snapshot, decision: Decision, evidence: TUNEvidence, bindingIncident: Bool,
                 settings: Settings, dryRun: Bool, log: @escaping (String) -> Void) {
        guard let ticket = pending else { return }
        guard !dryRun, settings.canReopenDesktop else { cancel(); return }
        guard ticket.terminated else { resetWindow(); return }
        guard !running() else {
            cancel()
            log("Reopen cancelled: Desktop is already running")
            return
        }
        let now = clock()
        guard window.ready(s, decision: decision, evidence: evidence, settings: settings,
                           bindingIncident: bindingIncident, now: now) else { return }
        if let lastLaunch, now - lastLaunch < 60 { return }
        cancel()
        guard ticket.matches(claudeID), s.coreIdentity?.isSameProcess() == true else {
            log("Reopen cancelled: app or core identity changed")
            return
        }
        lastLaunch = now
        log("Reopening Desktop after stable checks; listener=\(s.listenerCheck.statusName)")
        launch(ticket.url, log)
    }

    private static func open(_ url: URL, log: @escaping (String) -> Void) {
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.addsToRecentItems = false
        options.createsNewApplicationInstance = false
        options.promptsUserIfNeeded = false
        NSWorkspace.shared.openApplication(at: url, configuration: options) { app, error in
            if let app { log("Reopen succeeded pid=\(app.processIdentifier)") }
            else { log("Reopen failed code=\((error as NSError?)?.code ?? -1)") }
        }
    }
}
