import Foundation
import Network

struct TunIPv6: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let ipDisplay: String
    let ipAddr: IPv6Address
}

enum TunInterfaceFinder {
    static func findAll() -> [TunIPv6] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }

        var out: [TunIPv6] = []
        var cur = first
        while true {
            let ifa = cur.pointee
            if (ifa.ifa_flags & UInt32(IFF_POINTOPOINT)) != 0,
               let sa = ifa.ifa_addr,
               sa.pointee.sa_family == UInt8(AF_INET6) {

                let sin6 = UnsafePointer<sockaddr_in6>(OpaquePointer(sa))
                var addr = sin6.pointee.sin6_addr

                var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                if let cstr = inet_ntop(AF_INET6, &addr, &buf, socklen_t(INET6_ADDRSTRLEN)) {
                    let ip = String(cString: cstr)
                    let name = String(cString: ifa.ifa_name)

                    if ip.hasSuffix("::1") {
                        let isLinkLocal = ip.hasPrefix("fe80:")
                        let display = isLinkLocal ? "\(ip)%\(name)" : ip
                        if let addrObj = IPv6Address(ip) {
                            out.append(.init(name: name, ipDisplay: display, ipAddr: addrObj))
                        }
                    }
                }
            }
            guard let next = ifa.ifa_next else { break }
            cur = next
        }
        return out
    }
}
