import Foundation
import Darwin

public enum PreviewSafety {
    private final class DNSResult: @unchecked Sendable {
        private let lock = NSLock()
        private var value: String?
        func set(_ value: String?) { lock.lock(); defer { lock.unlock() }; self.value = value }
        func get() -> String? { lock.lock(); defer { lock.unlock() }; return value }
    }
    private static let dnsSlots = DispatchSemaphore(value: 2)
    /// Conservative IPv4 policy: only globally routable unicast destinations are eligible.
    public static func isPublicIPv4(_ address: String) -> Bool {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let numbers = parts.compactMap { UInt8($0) }
        guard numbers.count == 4 else { return false }
        let a = numbers[0], b = numbers[1], c = numbers[2]
        if a == 0 || a == 10 || a == 127 || a >= 224 { return false }
        if a == 100 && (64...127).contains(b) { return false }
        if a == 169 && b == 254 { return false }
        if a == 172 && (16...31).contains(b) { return false }
        if a == 192 && (b == 0 || b == 168 || (b == 88 && c == 99)) { return false }
        if a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100)) { return false }
        if a == 203 && b == 0 && c == 113 { return false }
        return true
    }

    public static func validate(_ url: URL) -> (host: String, port: Int)? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              host.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46 }),
              !host.hasSuffix(".local"), host != "localhost" else { return nil }
        var literal = in_addr()
        if inet_pton(AF_INET, host, &literal) == 1 && !isPublicIPv4(host) { return nil }
        let port = parts.port ?? (scheme == "https" ? 443 : 80)
        guard port == 80 || port == 443 else { return nil }
        return (host, port)
    }

    public static func resolvePublicIPv4(_ host: String) -> String? {
        guard dnsSlots.wait(timeout: .now() + 4) == .success else { return nil }
        let result = DNSResult()
        let completed = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            result.set(resolveIPv4Synchronously(host))
            dnsSlots.signal()
            completed.signal()
        }
        guard completed.wait(timeout: .now() + 4) == .success else { return nil }
        return result.get()
    }

    private static func resolveIPv4Synchronously(_ host: String) -> String? {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM, ai_protocol: IPPROTO_TCP, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return nil }
        defer { freeaddrinfo(first) }
        var addresses: [String] = []
        var current: UnsafeMutablePointer<addrinfo>? = first
        while let item = current {
            let address = item.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            var value = address
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &value, &buffer, socklen_t(buffer.count)) != nil else { return nil }
            let text = String(cString: buffer)
            guard isPublicIPv4(text) else { return nil }
            addresses.append(text)
            current = item.pointee.ai_next
        }
        return addresses.first
    }
}
