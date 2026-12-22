import Foundation

/// Fetch the two large tables alongside the fast checks. A completed pair
/// is consumed once, and only by the core and generation that requested it.
final class ControlReads {
    struct Result {
        var object: [String: Any]?
        var issue: String?
    }

    struct Tables {
        var connections: Result?
        var rules: Result?
        var pending: Bool { connections == nil || rules == nil }
    }

    typealias Fetch = (String, String, CoreIdentity, Double) -> Result

    private final class Batch {
        let peer: CoreIdentity
        let socket: String
        let started: Double
        let group = DispatchGroup()
        private var tables = Tables()
        private let lock = NSLock()

        init(peer: CoreIdentity, socket: String, started: Double) {
            self.peer = peer
            self.socket = socket
            self.started = started
        }

        func store(_ result: Result, for path: String) {
            lock.lock()
            defer { lock.unlock() }
            if path == "/connections" { tables.connections = result }
            else { tables.rules = result }
        }

        func read() -> Tables {
            lock.lock()
            defer { lock.unlock() }
            return tables
        }
    }

    private let queue = DispatchQueue(label: "local.claude-proxy-guard.tables",
                                      qos: .userInitiated, attributes: .concurrent)
    private let fetch: Fetch
    private let now: () -> Double
    private let wait: Double
    private let timeout = 10.0
    private var batch: Batch?

    init(wait: Double = 0.15, now: @escaping () -> Double = uptimeSeconds, fetch: @escaping Fetch = live) {
        self.wait = wait
        self.now = now
        self.fetch = fetch
    }

    static func live(_ path: String, _ socket: String, _ peer: CoreIdentity, _ timeout: Double) -> Result {
        var detail: String?
        let value = readFromCore(path, socketPath: socket, peer: peer, timeout: timeout, detail: &detail)
        return Result(object: value, issue: detail)
    }

    /// Only the serial inspection worker owns the active batch.
    func invalidate() { batch = nil }

    func read(socket: String, peer: CoreIdentity) -> Tables {
        let current: Batch
        if let batch, batch.peer == peer, batch.socket == socket {
            current = batch
        } else {
            current = Batch(peer: peer, socket: socket, started: now())
            batch = current
            for path in ["/connections", "/rules"] {
                queue.async(group: current.group) { [fetch, timeout] in
                    current.store(fetch(path, socket, peer, timeout), for: path)
                }
            }
        }
        _ = current.group.wait(timeout: .now() + wait)
        let result = current.read()
        if !result.pending { batch = nil }
        guard now() - current.started <= timeout + 2, peer.isSameProcess() == true else {
            invalidate()
            let error = Result(issue: "tables:expired-or-core-changed")
            return Tables(connections: error, rules: error)
        }
        return result
    }
}
