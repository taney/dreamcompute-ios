import Foundation

enum SSHHostSelection {
    static func isIPv4(_ addr: String) -> Bool {
        let parts = addr.split(separator: ".").compactMap { Int($0) }
        return parts.count == 4 && parts.allSatisfy { (0...255).contains($0) }
    }

    static func isIPv6(_ addr: String) -> Bool {
        addr.contains(":")
    }

    static func isPrivateIPv4(_ addr: String) -> Bool {
        let parts = addr.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        if parts[0] == 10 { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
        if parts[0] == 127 { return true }
        if parts[0] == 169 && parts[1] == 254 { return true }
        return false
    }

    static func isPublicIPv4(_ addr: String) -> Bool {
        isIPv4(addr) && !isPrivateIPv4(addr)
    }

    static func isPrivateIPv6(_ addr: String) -> Bool {
        let lower = addr.lowercased()
        if lower == "::1" { return true }
        if lower.hasPrefix("fe80:") { return true }
        if lower.hasPrefix("fc") || lower.hasPrefix("fd") { return true }
        return false
    }

    static func isPublicIPv6(_ addr: String) -> Bool {
        isIPv6(addr) && !isPrivateIPv6(addr)
    }

    static func isPublic(_ addr: String) -> Bool {
        isPublicIPv4(addr) || isPublicIPv6(addr)
    }

    /// Reachable SSH targets, public IPv4 first, then public IPv6, then private addresses.
    static func rankedAddresses(for server: CloudServer) -> [String] {
        let unique = Array(NSOrderedSet(array: server.addresses.map(\.addr))) as? [String] ?? server.addresses.map(\.addr)
        return unique.sorted { lhs, rhs in
            rank(lhs) < rank(rhs)
        }
    }

    static func preferredHost(for server: CloudServer) -> String {
        rankedAddresses(for: server).first ?? ""
    }

    static func fallbackHosts(for server: CloudServer, preferred: String) -> [String] {
        rankedAddresses(for: server).filter { $0 != preferred }
    }

    private static func rank(_ addr: String) -> Int {
        if isPublicIPv4(addr) { return 0 }
        if isPublicIPv6(addr) { return 1 }
        if isIPv4(addr) { return 2 }
        if isIPv6(addr) { return 3 }
        return 4
    }
}
