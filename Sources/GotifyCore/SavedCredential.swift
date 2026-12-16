import Foundation

/// The server and token are stored together so interrupted settings writes cannot mix accounts.
public struct SavedCredential: Codable, Equatable, Sendable {
    public let serverURL: String
    public let token: String
    public init(serverURL: String, token: String) { self.serverURL = serverURL; self.token = token }
    public func matches(serverURL: String) -> Bool { self.serverURL == serverURL }
}

/// Serialize Keychain operations away from the UI.
public actor CredentialSession {
    private let read: () throws -> String?
    private let write: (String) throws -> Void
    public init(store: TokenStore) { read = store.read; write = store.save }
    init(read: @escaping () throws -> String?, write: @escaping (String) throws -> Void) {
        self.read = read
        self.write = write
    }

    public private(set) var cached: SavedCredential?

    public func load() throws -> SavedCredential? {
        if let cached { return cached }
        guard let raw = try read() else { return nil }
        cached = try JSONDecoder().decode(SavedCredential.self, from: Data(raw.utf8))
        return cached
    }

    public func save(_ record: SavedCredential) throws {
        guard record != cached else { return }
        try write(String(decoding: JSONEncoder().encode(record), as: UTF8.self))
        cached = record
    }
}
