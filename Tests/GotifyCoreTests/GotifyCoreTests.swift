import XCTest
@testable import GotifyCore

final class GotifyCoreTests: XCTestCase {
    func testEndpointPreservesPrefixAndUsesHeader() throws {
        let endpoint = try GotifyEndpoint("https://example.org/gotify/")
        let request = try endpoint.request("message", token: "secret", query: [.init(name: "limit", value: "100")])
        XCTAssertEqual(request.url?.absoluteString, "https://example.org/gotify/message?limit=100")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Gotify-Key"), "secret")
        XCTAssertFalse(request.url!.absoluteString.contains("secret"))
    }

    func testRejectsURLCredentialsAndQuery() {
        XCTAssertThrowsError(try GotifyEndpoint("https://user:password@example.org"))
        XCTAssertThrowsError(try GotifyEndpoint("http://example.org/?token=secret"))
    }

    func testRefreshPreservesConcurrentInsertAndDelete() async {
        let old = Message(id: 1, appid: 1, message: "old")
        let new = Message(id: 2, appid: 1, message: "new")
        let store = MessageStore(initial: [old])
        let refresh = await store.beginRefresh()
        await store.remove(id: 1)
        await store.insert(new)
        await store.applyRefresh([old], started: refresh)
        let snapshot = await store.snapshot()
        XCTAssertEqual(snapshot, [new])
    }

    func testResetInvalidatesRefreshAndLimitIsBounded() async {
        let store = MessageStore(limit: 1)
        let refresh = await store.beginRefresh()
        await store.reset()
        await store.applyRefresh([Message(id: 1, appid: 1, message: "stale")], started: refresh)
        await store.insert(Message(id: 2, appid: 1, message: "older"))
        await store.insert(Message(id: 3, appid: 1, message: "newer"))
        let snapshot = await store.snapshot()
        XCTAssertEqual(snapshot.map(\.id), [3])
    }
}

extension GotifyCoreTests {
    func testNotificationPauseAndQuietHours() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: hour))! }
        let policy = NotificationPolicy(minimumPriority: 3, pause: .until(date(10)), quietHoursEnabled: true, quietStart: 22, quietEnd: 7)
        XCTAssertFalse(policy.allows(priority: 4, at: date(6), calendar: calendar))
        XCTAssertFalse(policy.allows(priority: 4, at: date(9), calendar: calendar))
        XCTAssertTrue(policy.allows(priority: 4, at: date(10), calendar: calendar))
        XCTAssertFalse(policy.allows(priority: 2, at: date(12), calendar: calendar))
        XCTAssertFalse(policy.allows(priority: 4, at: date(23), calendar: calendar))
        let equal = NotificationPolicy(quietHoursEnabled: true, quietStart: 7, quietEnd: 7)
        XCTAssertTrue(equal.allows(priority: 0, at: date(7), calendar: calendar))
    }
}

extension GotifyCoreTests {
    func testCacheRoundTripAndPermissions() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("messages.json")
        let cache = CacheFile(url: file)
        let message = Message(id: 1, appid: 7, message: "content")
        try await cache.write([message], version: 2)
        try await cache.write([], version: 1)
        let loaded = try await cache.read()
        XCTAssertEqual(loaded, [message])
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }
}

extension GotifyCoreTests {
    func testApplicationImagePathRejectsUntrustedHostsAndTraversal() throws {
        let endpoint = try GotifyEndpoint("http://localhost/gotify")
        XCTAssertEqual(try endpoint.imagePath("image/icon.png"), "image/icon.png")
        XCTAssertEqual(try endpoint.imagePath("/gotify/image/icon.png"), "image/icon.png")
        XCTAssertThrowsError(try endpoint.imagePath("https://elsewhere.example/icon.png"))
        XCTAssertThrowsError(try endpoint.imagePath("../message"))
        XCTAssertThrowsError(try endpoint.imagePath("%2e%2e/message"))
    }
}

extension GotifyCoreTests {
    func testOldConnectionCannotInsertAfterAccountChange() async {
        let store = MessageStore()
        let oldScope = await store.currentScope()
        await store.reset()
        let accepted = await store.insert(Message(id: 10, appid: 1, message: "old account"), in: oldScope)
        let snapshot = await store.snapshot()
        XCTAssertFalse(accepted)
        XCTAssertTrue(snapshot.isEmpty)
    }
}

extension GotifyCoreTests {
    func testPreviewAddressAndURLPolicy() {
        for ip in ["127.0.0.1", "10.1.2.3", "169.254.169.254", "172.16.1.1", "192.168.1.1", "100.64.0.1", "::1", "198.51.100.4", "224.0.0.1"] {
            XCTAssertFalse(PreviewSafety.isPublicIPv4(ip), ip)
        }
        XCTAssertTrue(PreviewSafety.isPublicIPv4("8.8.8.8"))
        XCTAssertNil(PreviewSafety.validate(URL(string: "http://localhost/test")!))
        XCTAssertNil(PreviewSafety.validate(URL(string: "http://user:password@example.com/")!))
        XCTAssertNil(PreviewSafety.validate(URL(string: "http://example.com:8080/")!))
        XCTAssertNotNil(PreviewSafety.validate(URL(string: "https://example.com/a")!))
    }
}

extension GotifyCoreTests {
    func testPreviewLoaderRejectsLoopbackBeforeRequest() {
        XCTAssertNil(LinkPreviewLoader.load(URL(string: "http://127.0.0.1/")!))
        XCTAssertNil(LinkPreviewLoader.load(URL(string: "http://169.254.169.254/")!))
        XCTAssertNil(LinkPreviewLoader.load(URL(string: "https://example.com/?token=private")!, forbiddenToken: "private"))
    }
}

extension GotifyCoreTests {
    func testPreviewRedirectToPrivateAddressIsNeverRequested() {
        let start = URL(string: "https://example.com/")!
        var requests: [URL] = []
        let response = LinkPreviewLoader.fetch(start, forbiddenToken: nil, resolve: { _ in "8.8.8.8" }, request: { url, _, _, _ in
            requests.append(url)
            return .init(status: 302, headers: ["location": "http://127.0.0.1/secret"], body: Data(), url: url)
        })
        XCTAssertNil(response)
        XCTAssertEqual(requests, [start])
    }

    func testPreviewRejectsPrivateDNSAnswer() {
        var requested = false
        let result = LinkPreviewLoader.fetch(URL(string: "https://example.com/")!, forbiddenToken: nil, resolve: { _ in "127.0.0.1" }, request: { _, _, _, _ in requested = true; return nil })
        XCTAssertNil(result)
        XCTAssertFalse(requested)
    }
}

extension GotifyCoreTests {
    func testCacheHasByteBudgetAsWellAsCountLimit() async {
        let body = String(repeating: "x", count: 9 * 1024 * 1024)
        let store = MessageStore(limit: 100)
        await store.insert(Message(id: 1, appid: 1, message: body))
        await store.insert(Message(id: 2, appid: 1, message: body))
        let snapshot = await store.snapshot()
        XCTAssertEqual(snapshot.map(\.id), [2])
    }
}

extension GotifyCoreTests {
    func testMessagesSortByValidDateAndUseIDForInvalidDates() async {
        let store = MessageStore(initial: [
            Message(id: 1, appid: 1, message: "newest", date: "2026-12-02T12:00:00Z"),
            Message(id: 2, appid: 1, message: "older", date: "2026-12-01T12:00:00.123Z"),
            Message(id: 3, appid: 1, message: "missing date"),
            Message(id: 4, appid: 1, message: "invalid date", date: "bad")
        ])
        let snapshot = await store.snapshot()
        XCTAssertEqual(snapshot.map(\.id), [1, 2, 4, 3])
    }
}

extension GotifyCoreTests {
    func testApplicationCacheNeverPersistsServerApplicationToken() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("applications.json")
        let serverResponse = Data(#"[{"id":1,"name":"Backup","image":"image/foo.png","token":"application-secret"}]"#.utf8)
        let applications = try JSONDecoder().decode([Application].self, from: serverResponse)
        let cache = ApplicationCache(url: url)
        try await cache.write(applications, version: 2)
        try await cache.write([], version: 1)
        let loaded = try await cache.read()
        XCTAssertEqual(loaded, applications)
        let raw = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(raw.contains("application-secret"))
    }
}

extension GotifyCoreTests {
    func testIconCacheRejectsWritesFromPreviousServer() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = IconCache(directory: dir)
        let old = await cache.scope()
        try await cache.write(Data([1, 2, 3]), key: "one", scope: old)
        let saved = try await cache.read(key: "one", scope: old)
        XCTAssertEqual(saved, Data([1, 2, 3]))
        try await cache.clear()
        try await cache.write(Data([4]), key: "one", scope: old)
        let current = await cache.scope()
        let result = try await cache.read(key: "one", scope: current)
        XCTAssertNil(result)
    }
}

extension GotifyCoreTests {
    func testStreamDeduplicationIsIndependentOfConcurrentRefresh() async {
        let store = MessageStore()
        var seen = SeenMessageIDs(initial: await store.snapshot().map(\.id), capacity: 3)
        let refresh = await store.beginRefresh()
        let live = Message(id: 2, appid: 1, message: "new")
        await store.applyRefresh([live], started: refresh)
        XCTAssertTrue(seen.insert(live.id))
        XCTAssertFalse(seen.insert(live.id))
        XCTAssertTrue(seen.insert(3))
        XCTAssertTrue(seen.insert(4))
        XCTAssertTrue(seen.insert(5))
        XCTAssertTrue(seen.insert(2))
    }
}

extension GotifyCoreTests {
    func testSavedCredentialRemainsBoundToItsServer() throws {
        let saved = SavedCredential(serverURL: "https://first.example/gotify", token: "temporary-test-token")
        let restored = try JSONDecoder().decode(SavedCredential.self, from: JSONEncoder().encode(saved))
        XCTAssertTrue(restored.matches(serverURL: "https://first.example/gotify"))
        XCTAssertFalse(restored.matches(serverURL: "https://other.example/gotify"))
    }
}

extension GotifyCoreTests {
    func testPosterExtraction() {
        let parsed = MessageImage.extract(from: "Episode downloaded\n\r![](https://example.org/poster.jpg)\n![Art](https://example.org/art.png)")
        XCTAssertEqual(parsed.body, "Episode downloaded")
        XCTAssertEqual(parsed.images.map(\.alt), ["", "Art"])
        XCTAssertEqual(parsed.images.first?.url.path, "/poster.jpg")
        XCTAssertTrue(MessageImage.extract(from: "![](file:///tmp/x) ![](https://localhost/image)").images.isEmpty)
        XCTAssertEqual(MessageImage.extract(from: String(repeating: "![](https://example.org/art.png)", count: 10)).images.count, 4)
    }
}

extension GotifyCoreTests {
    func testInboxPreferences() throws {
        let message = Message(id: 42, appid: 3, message: "Disk offline", title: "Café")
        XCTAssertTrue(message.matches("disk", application: "Storage"))
        XCTAssertTrue(message.matches("CAFE", application: "Storage"))
        XCTAssertTrue(message.matches("stor", application: "Storage"))
        XCTAssertFalse(message.matches("other", application: "Storage"))
        var inbox = Inbox()
        inbox.reconcile([message], arriving: 42)
        XCTAssertTrue(inbox.unread.isEmpty)
        inbox.indicators = true
        inbox.reconcile([message])
        XCTAssertTrue(inbox.unread.isEmpty)
        inbox.reconcile([message], arriving: 42)
        XCTAssertEqual(inbox.unread, [42])
        XCTAssertEqual(inbox.threshold(for: 3, default: 5), 5)
        inbox.rules[3] = Inbox.muted
        XCTAssertNil(inbox.threshold(for: 3, default: 5))
        inbox.rules[3] = 0
        XCTAssertEqual(inbox.threshold(for: 3, default: 5), 0)
        XCTAssertEqual(try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(inbox)), inbox)
        inbox.reconcile([])
        XCTAssertTrue(inbox.unread.isEmpty)
    }
}

extension GotifyCoreTests {
    func testCredentialSessionAcrossLaunchTestAndSave() async throws {
        let original = SavedCredential(serverURL: "https://example.org", token: "fixture")
        var reads = 0, writes = 0
        let session = CredentialSession(read: {
            reads += 1
            return String(decoding: try JSONEncoder().encode(original), as: UTF8.self)
        }, write: { _ in writes += 1 })
        async let launch = session.load()
        async let test = session.load()
        _ = try await (launch, test)
        _ = try await session.load()
        try await session.save(original)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(writes, 0)
        let new = SavedCredential(serverURL: original.serverURL, token: "replacement")
        try await session.save(new)
        let current = try await session.load()
        XCTAssertTrue(current == new)
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(reads, 1)
    }
}
