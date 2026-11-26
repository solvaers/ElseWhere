import Foundation
import UIKit

/// Small helpers that look at or open parts of the system outside the app.
@MainActor
enum SystemLinks {
    /// Opens Settings → Privacy & Security → Developer Mode.
    ///
    /// `App-prefs:` deep links are not public API, so each target is tried in
    /// turn and the app's own settings page is the last resort.
    static func openDeveloperMode() {
        open([
            "App-prefs:Privacy&path=DEVELOPER_MODE",
            "prefs:root=Privacy&path=DEVELOPER_MODE",
            "App-prefs:Privacy",
            UIApplication.openSettingsURLString,
        ])
    }

    private static func open(_ candidates: [String]) {
        guard let first = candidates.first else { return }
        guard let url = URL(string: first) else {
            open(Array(candidates.dropFirst()))
            return
        }
        UIApplication.shared.open(url) { success in
            if !success { Task { @MainActor in open(Array(candidates.dropFirst())) } }
        }
    }
}

/// Detects whether a local VPN tunnel such as LocalDevVPN is up.
///
/// LocalDevVPN brings up a `utun` interface with an address in the same
/// private range as the device address it loops back (10.7.0.x by default).
enum VPNStatus {
    static func isLoopbackTunnelUp(deviceIP: String) -> Bool {
        let prefix = deviceIP.split(separator: ".").prefix(2).joined(separator: ".") + "."
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return false }
        defer { freeifaddrs(list) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let name = String(cString: ptr.pointee.ifa_name)
            guard name.hasPrefix("utun"), let addr = ptr.pointee.ifa_addr,
                  Int32(addr.pointee.sa_family) == AF_INET else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(MemoryLayout<sockaddr_in>.size), &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0,
               String(cString: host).hasPrefix(prefix) {
                return true
            }
        }
        return false
    }
}
