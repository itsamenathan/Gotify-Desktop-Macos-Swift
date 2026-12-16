import Foundation
import XCTest
@testable import GotifyCore

final class LiveServerTests: XCTestCase {
    func testServerAuthenticationFetchDeleteAndStream() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["GOTIFY_TEST_URL"], let token = env["GOTIFY_TEST_CLIENT_TOKEN"], let appToken = env["GOTIFY_TEST_APP_TOKEN"] else {
            throw XCTSkip("Set GOTIFY_TEST_URL and GOTIFY_TEST_CLIENT_TOKEN for the disposable-server test")
        }
        let api = try GotifyAPI(baseURL: url, token: token)
        let apps = try await api.applications()
        XCTAssertFalse(apps.isEmpty)
        let messages = try await api.recentMessages(limit: 2000)
        XCTAssertGreaterThan(messages.count, 200)
        XCTAssertEqual(Set(messages.map(\.id)).count, messages.count)
        let ws = try api.webSocket()
        ws.resume()
        defer { ws.cancel(with: .goingAway, reason: nil) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ws.sendPing { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        var post = URLRequest(url: URL(string: url + "/message")!)
        post.httpMethod = "POST"
        post.setValue(appToken, forHTTPHeaderField: "X-Gotify-Key")
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.httpBody = Data(#"{"message":"stream-test"}"#.utf8)
        let (_, postResponse) = try await URLSession.shared.data(for: post)
        XCTAssertEqual((postResponse as? HTTPURLResponse)?.statusCode, 200)
        let frame = try await ws.receive()
        let frameData: Data
        switch frame {
        case .data(let value): frameData = value
        case .string(let value): frameData = Data(value.utf8)
        @unknown default: throw GotifyError.invalidResponse
        }
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: frameData).message, "stream-test")
        try await api.deleteMessage(id: messages[0].id)
        let remaining = try await api.recentMessages(limit: 2000)
        XCTAssertFalse(remaining.contains { $0.id == messages[0].id })
        let bad = try GotifyAPI(baseURL: url, token: "invalid-token")
        do { _ = try await bad.applications(); XCTFail("Expected unauthorized") }
        catch { XCTAssertEqual(error as? GotifyError, .unauthorized) }
    }
}

extension LiveServerTests {
    func testPublicPreviewWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["GOTIFY_TEST_PUBLIC_PREVIEW"] == "1" else { throw XCTSkip("Public network test disabled") }
        let preview = LinkPreviewLoader.load(URL(string: "https://example.com/")!)
        XCTAssertEqual(preview?.title, "Example Domain")
    }
}

extension LiveServerTests {
    func testKeychainWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["GOTIFY_TEST_KEYCHAIN"] == "1" else { throw XCTSkip("Keychain test disabled") }
        let store = TokenStore(service: "net.gotify.desktop.swift.test.\(UUID().uuidString)")
        defer { try? store.delete() }
        XCTAssertNil(try store.read())
        try store.save("temporary-test-token")
        XCTAssertEqual(try store.read(), "temporary-test-token")
        try store.save("replacement-test-token")
        XCTAssertEqual(try store.read(), "replacement-test-token")
        try store.delete()
        XCTAssertNil(try store.read())
    }
}
