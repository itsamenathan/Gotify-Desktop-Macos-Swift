import Foundation

/// Stores snapshots atomically and rejects writes older than the latest accepted state.
public typealias CacheFile = SnapshotFile<Message>
public typealias ApplicationCache = SnapshotFile<Application>

public actor SnapshotFile<Record: Codable> {
    private let maximumBytes: Int
    private let url: URL
    private var latestVersion: UInt64?
    public init(url: URL, maximumBytes: Int? = nil) {
        self.url = url
        self.maximumBytes = maximumBytes ?? (Record.self == Message.self ? 128 : 16) * 1024 * 1024
    }

    public func read() throws -> [Record] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (attrs[.size] as? NSNumber)?.intValue ?? 0 <= maximumBytes else { throw GotifyError.responseTooLarge }
        return try JSONDecoder().decode([Record].self, from: Data(contentsOf: url))
    }

    public func write(_ messages: [Record], version: UInt64) throws {
        if let latestVersion, version < latestVersion { return }
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let data = try JSONEncoder().encode(messages)
        guard data.count <= maximumBytes else { throw GotifyError.responseTooLarge }
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        latestVersion = version
    }
}
