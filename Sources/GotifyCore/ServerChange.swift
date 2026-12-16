import Foundation

/// A pending change prevents startup from reading a previous account's files.
public struct ServerChange {
    private let directory: URL
    private var marker: URL { directory.appendingPathComponent("pending-change") }
    public init(directory: URL) { self.directory = directory }
    public func begin() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data().write(to: marker, options: .atomic)
    }
    public func recover(defaults: UserDefaults) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: marker.path) else { return }
        for name in ["messages.json", "applications.json", "icons"] {
            let file = directory.appendingPathComponent(name)
            if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
        }
        defaults.removeObject(forKey: "inbox")
        try finish()
    }
    public func finish() throws { try FileManager.default.removeItem(at: marker) }
}
