import Foundation
import CryptoKit

/// Bounded, private on-disk icons, scoped to the current server configuration.
public actor IconCache {
    private let directory: URL
    private var epoch = UUID()
    public init(directory: URL) { self.directory = directory }
    public func scope() -> UUID { epoch }
    private func url(_ key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest)
    }
    public func read(key: String, scope: UUID) throws -> Data? {
        guard scope == epoch else { return nil }
        let file = url(key)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        guard (attrs[.size] as? NSNumber)?.intValue ?? 0 <= 524_288 else { return nil }
        return try Data(contentsOf: file)
    }
    public func write(_ data: Data, key: String, scope: UUID) throws {
        guard scope == epoch, data.count <= 524_288 else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let file = url(key)
        try data.write(to: file, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
        let oldestFirst = files.sorted { left, right in
            let a = (try? left.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? right.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a < b
        }
        for old in oldestFirst.prefix(max(0, oldestFirst.count - 64)) { try? fm.removeItem(at: old) }
    }
    public func clear() throws {
        epoch = UUID()
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }
}
