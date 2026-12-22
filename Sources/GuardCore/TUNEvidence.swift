import Darwin
import Foundation
import SystemConfiguration

struct VerifiedTUN {
    let device: String
    let core: CoreIdentity?
    let routes: [String]
}

enum TUNEvidence { case active, tunnelDown, coreDown, inconclusive }

/// Unknown is deliberately different from both "offline" and "ready".
/// Any non-loopback IPv4/IPv6 address outside the expected tunnel counts as
/// potential egress. A link-local address alone cannot authorize a relaunch.
enum Uplink { case present, absent, unknown }

func uplinkState(excluding device: String) -> Uplink {
    var interfaces: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&interfaces) == 0, let first = interfaces else { return .unknown }
    defer { freeifaddrs(interfaces) }
    var current: UnsafeMutablePointer<ifaddrs>? = first
    var sawTunnel = false, sawOther = false
    while let entry = current {
        defer { current = entry.pointee.ifa_next }
        let flags = entry.pointee.ifa_flags
        guard flags & UInt32(IFF_UP) != 0, flags & UInt32(IFF_LOOPBACK) == 0,
              let address = entry.pointee.ifa_addr else { continue }
        let family = Int32(address.pointee.sa_family)
        guard family == AF_INET || family == AF_INET6 else { continue }
        let name = String(cString: entry.pointee.ifa_name)
        if name == device { sawTunnel = true; continue }
        sawOther = true
        guard flags & UInt32(IFF_RUNNING) != 0, !name.hasPrefix("utun") else { continue }
        var ip = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &ip, socklen_t(ip.count),
                          nil, 0, NI_NUMERICHOST) == 0 else { continue }
        let host = String(cString: ip)
        if !host.hasPrefix("fe80:") && !host.hasPrefix("169.254.") && host != "::" && host != "0.0.0.0" {
            return .present
        }
    }
    return sawTunnel && !sawOther ? .absent : .unknown
}

func routeInterface(for destination: String) -> String? {
    // Query the kernel routing table. This command does not send a packet.
    let process = Process()
    let output = Pipe()
    let complete = DispatchSemaphore(value: 0)
    process.executableURL = URL(fileURLWithPath: "/sbin/route")
    process.arguments = ["-n", "get", destination]
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    process.terminationHandler = { _ in complete.signal() }
    do { try process.run() } catch { return nil }
    guard complete.wait(timeout: .now() + 0.35) == .success else {
        if process.isRunning { process.terminate() }
        return nil
    }
    guard process.terminationStatus == 0 else { return nil }
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    for line in text.split(separator: "\n") {
        let fields = line.split(whereSeparator: { $0.isWhitespace })
        if fields.count == 2 && fields[0] == "interface:" { return String(fields[1]) }
    }
    return nil
}

func captureTUN(for sample: Snapshot, reusing baseline: VerifiedTUN?) -> VerifiedTUN? {
    guard sample.clashRunning && sample.coreAvailable && !sample.directMode && sample.tun,
          let device = sample.tunDevice else { return nil }
    if let baseline, baseline.device == device && baseline.core == sample.coreIdentity { return baseline }
    let candidates = ["1.1.1.1", "9.9.9.9", "208.67.222.222"]
    let routes = candidates.filter { routeInterface(for: $0) == device }
    return VerifiedTUN(device: device, core: sample.coreIdentity, routes: routes)
}

func inspectTUN(_ baseline: VerifiedTUN?) -> TUNEvidence {
    guard let baseline else { return .inconclusive }
    let liveCore = baseline.core?.isSameProcess()
    if liveCore == false { return .coreDown }
    guard let up = tunInterfaceIsUp(baseline.device) else { return .inconclusive }
    if !up { return .tunnelDown }
    guard liveCore == true && baseline.routes.count >= 2 else { return .inconclusive }
    let interfaces = baseline.routes.map { routeInterface(for: $0) }
    if interfaces.contains(where: { $0 != nil && $0 != baseline.device }) { return .tunnelDown }
    return interfaces.allSatisfy { $0 == baseline.device } ? .active : .inconclusive
}

func clashSystemProxy(_ config: [String: Any]) -> Bool {
    guard let proxy = SCDynamicStoreCopyProxies(nil) as? [String: Any],
          (proxy[kSCPropNetProxiesHTTPSEnable as String] as? NSNumber)?.boolValue == true,
          let host = proxy[kSCPropNetProxiesHTTPSProxy as String] as? String,
          ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host.lowercased()),
          let port = proxy[kSCPropNetProxiesHTTPSPort as String] as? Int,
          port > 0
    else { return false }
    let validPorts = [config["mixed-port"] as? Int, config["port"] as? Int].compactMap { $0 }.filter { $0 > 0 }
    return validPorts.contains(port)
}

func configuredTUNDevice(_ config: [String: Any]) -> String? {
    guard let tun = config["tun"] as? [String: Any],
          tun["enable"] as? Bool == true,
          tun["auto-route"] as? Bool == true,
          let device = tun["device"] as? String,
          !device.isEmpty
    else { return nil }
    return device
}

func tunInterfaceIsUp(_ device: String) -> Bool? {
    var interfaces: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
    defer { freeifaddrs(interfaces) }
    var current: UnsafeMutablePointer<ifaddrs>? = first
    while let entry = current {
        if String(cString: entry.pointee.ifa_name) == device,
           entry.pointee.ifa_flags & UInt32(IFF_UP) != 0 { return true }
        current = entry.pointee.ifa_next
    }
    return false
}
