import Foundation

/// Finds the ports of the phone's own remote-pairing services through Bonjour.
///
/// iOS advertises `_remotepairing._tcp` (and, on some setups, `_remoted._tcp`)
/// on a port it picks at boot. Other devices on the same Wi-Fi may advertise
/// the same services, so results whose addresses belong to this iPhone come
/// first.
final class ServiceLocator: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    struct Found {
        let type: String
        let port: Int
        let addresses: [String]
        let isThisDevice: Bool
    }

    private var browsers: [NetServiceBrowser] = []
    private var pending: [NetService] = []
    private var found: [Found] = []
    private let ownAddresses = ServiceLocator.localAddresses()

    /// Browses for `timeout` seconds on a private run loop and returns what it saw.
    static func find(types: [String], timeout: TimeInterval = 3) -> [Found] {
        var result: [Found] = []
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            let locator = ServiceLocator()
            locator.start(types: types)
            RunLoop.current.run(until: Date().addingTimeInterval(timeout))
            locator.stop()
            result = locator.found
            done.signal()
        }
        thread.name = "ElseWhere.bonjour"
        thread.start()
        done.wait()
        return result.sorted { $0.isThisDevice && !$1.isThisDevice }
    }

    private func start(types: [String]) {
        for type in types {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browser.searchForServices(ofType: type, inDomain: "local.")
            browsers.append(browser)
        }
    }

    private func stop() {
        browsers.forEach { $0.stop() }
        pending.forEach { $0.stop() }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        pending.append(service)
        service.resolve(withTimeout: 2)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard sender.port > 0 else { return }
        let addresses = (sender.addresses ?? []).compactMap(Self.string(from:))
        let mine = addresses.contains { ownAddresses.contains($0) }
        if !found.contains(where: { $0.type == sender.type && $0.port == sender.port && $0.addresses == addresses }) {
            found.append(Found(type: sender.type, port: sender.port, addresses: addresses, isThisDevice: mine))
        }
    }

    private static func string(from data: Data) -> String? {
        data.withUnsafeBytes { raw -> String? in
            guard let sa = raw.baseAddress?.assumingMemoryBound(to: sockaddr.self) else { return nil }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(data.count), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else {
                return nil
            }
            return String(cString: host).components(separatedBy: "%").first
        }
    }

    private static func localAddresses() -> Set<String> {
        var result = Set<String>()
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return result }
        defer { freeifaddrs(list) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let addr = ptr.pointee.ifa_addr else { continue }
            let family = Int32(addr.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            let len = socklen_t(family == AF_INET ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                if let plain = String(cString: host).components(separatedBy: "%").first {
                    result.insert(plain)
                }
            }
        }
        return result
    }
}
