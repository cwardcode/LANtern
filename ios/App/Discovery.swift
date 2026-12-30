import Foundation
import Network

/// Finds hosts with the Bambu MQTT port (8883) open on the phone's /24 subnet.
/// Uses plain TCP connects, so it needs only the Local Network permission (no multicast entitlement).
enum PrinterDiscovery {
    static func localSubnetPrefix() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let i = ptr.pointee
            guard i.ifa_addr.pointee.sa_family == UInt8(AF_INET), String(cString: i.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(i.ifa_addr, socklen_t(i.ifa_addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let parts = String(cString: host).split(separator: ".")
            if parts.count == 4 { return parts.prefix(3).joined(separator: ".") }
        }
        return nil
    }

    static func scan() async -> [String] {
        guard let prefix = localSubnetPrefix() else { return [] }
        return await withTaskGroup(of: String?.self) { group in
            for n in 1...254 {
                let ip = "\(prefix).\(n)"
                group.addTask { await isOpen(ip, port: 8883) ? ip : nil }
            }
            var found: [String] = []
            for await ip in group { if let ip { found.append(ip) } }
            return found.sorted()
        }
    }

    static func isOpen(_ host: String, port: UInt16) async -> Bool {
        await withCheckedContinuation { cont in
            let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            let lock = NSLock()
            var done = false
            func finish(_ ok: Bool) {
                lock.lock(); defer { lock.unlock() }
                guard !done else { return }
                done = true
                conn.cancel()
                cont.resume(returning: ok)
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .cancelled: finish(false)
                default: break
                }
            }
            conn.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.2) { finish(false) }
        }
    }
}
