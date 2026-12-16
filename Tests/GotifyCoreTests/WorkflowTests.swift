import XCTest
@testable import GotifyCore

final class WorkflowTests: XCTestCase {
    @MainActor func testRefreshRacingStreamAndDeletePersistsNewestState() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = CacheFile(url: directory.appendingPathComponent("messages.json"))
        let sync = MessageSync(cache: cache)
        let old = Message(id: 1, appid: 1, message: "old")
        let new = Message(id: 2, appid: 1, message: "live")
        var arrivals = [Int64]()
        sync.publish = { _, id in arrivals.append(contentsOf: id) }
        try await sync.refresh(fetch: { [old] }, current: { true })
        try await sync.refresh(fetch: {
            _ = await sync.receive(new) { true }
            try await sync.delete(1) {}
            return [old]
        }, current: { true })
        let duplicate = await sync.receive(new) { true }
        XCTAssertFalse(duplicate)
        try await sync.refresh(fetch: { [old] }, current: { false })
        let saved = try await cache.read()
        XCTAssertEqual(saved, [new])
        XCTAssertEqual(arrivals, [2])
        do {
            try await sync.delete(2) { throw CancellationError() }
            XCTFail("Expected remote failure")
        } catch is CancellationError {}
        let retained = try await cache.read()
        XCTAssertEqual(retained, [new])
    }

    func testServerChangeRecovery() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: directory)
        }
        let change = ServerChange(directory: directory)
        try change.begin()
        defaults.set("old", forKey: "inbox")
        let file = directory.appendingPathComponent("messages.json")
        try Data("old".utf8).write(to: file)
        try ServerChange(directory: directory).recover(defaults: defaults)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNil(defaults.object(forKey: "inbox"))
        try Data("new".utf8).write(to: file)
        try change.recover(defaults: defaults)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testFilteredReadAndPausedReceipt() {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(9, forKey: "minimumPriority")
        var inbox = Inbox()
        inbox.indicators = true
        inbox.rules[1] = 2
        let messages = [Message(id: 1, appid: 1, message: "a", priority: 3), Message(id: 2, appid: 2, message: "b")]
        XCTAssertTrue(inbox.allowsNotification(messages[0], at: Date(), defaults: defaults))
        defaults.set(-1, forKey: "pauseUntil")
        XCTAssertFalse(inbox.allowsNotification(messages[0], at: Date(), defaults: defaults))
        for message in messages { inbox.reconcile(messages, arriving: message.id) }
        let filtered = inbox.matching(messages, application: nil, unreadOnly: true, query: "media", names: [1: "Media"])
        inbox.markRead(filtered)
        XCTAssertEqual(inbox.unread, [2])
    }
}

extension WorkflowTests {
    func testReplacedMessageReordersAndResetDropsPriorDates() async {
        let store = MessageStore()
        let first = Message(id: 1, appid: 1, message: "first", date: "2026-01-01T00:00:00Z")
        let second = Message(id: 2, appid: 1, message: "second", date: "2026-01-02T00:00:00Z")
        await store.insert(first)
        await store.insert(second)
        let before = await store.snapshot()
        XCTAssertEqual(before.first?.id, 2)
        await store.insert(Message(id: 1, appid: 1, message: "updated", date: "2026-01-03T00:00:00Z"))
        let after = await store.snapshot()
        XCTAssertEqual(after.first?.id, 1)
        await store.reset()
        await store.insert(first)
        await store.insert(second)
        let restored = await store.snapshot()
        XCTAssertEqual(restored.first?.id, 2)
    }
}

extension WorkflowTests {
    @MainActor func testBurstCombinesSnapshotsWithoutLosingUnreadOrDeletion() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = CacheFile(url: dir.appendingPathComponent("messages.json"))
        let sync = MessageSync(cache: cache)
        await sync.resize(2000)
        var updates = 0
        var unread = Set<Int64>()
        sync.publish = { messages, arrivals in
            updates += 1
            unread.formUnion(arrivals)
            unread.formIntersection(messages.map(\.id))
        }
        for id in 1...200 {
            let fresh = await sync.receive(Message(id: Int64(id), appid: 1, message: "message")) { true }
            XCTAssertTrue(fresh)
        }
        try await sync.delete(25) {}
        let persisted = try await cache.read()
        XCTAssertEqual(persisted.count, 199)
        XCTAssertEqual(unread, Set((1...200).map(Int64.init)).subtracting([25]))
        XCTAssertEqual(unread, Set(persisted.map(\.id)))
        XCTAssertLessThan(updates, 200)
        _ = await sync.receive(Message(id: 201, appid: 1, message: "last")) { true }
        await sync.flush()
        let reopened = try await cache.read()
        XCTAssertEqual(reopened.first?.id, 201)
    }

    func testOversizeWriteLeavesPreviousSnapshotReadable() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("messages.json")
        let cache = CacheFile(url: file, maximumBytes: 128)
        let original = Message(id: 1, appid: 1, message: "original")
        try await cache.write([original], version: 1)
        do {
            try await cache.write([Message(id: 2, appid: 1, message: String(repeating: "x", count: 256))], version: 2)
            XCTFail("Oversize write succeeded")
        } catch GotifyError.responseTooLarge {}
        let reopened = try await CacheFile(url: file, maximumBytes: 128).read()
        XCTAssertEqual(reopened, [original])
    }

    func testExplicitWindowIntentWinsOverStartup() {
        var early = WindowVisibility()
        early.show()
        early.attach(minimized: true)
        XCTAssertTrue(early.visible)
        var deferred = WindowVisibility()
        deferred.attach(minimized: true)
        XCTAssertFalse(deferred.visible)
        deferred.show()
        deferred.attach(minimized: true)
        XCTAssertTrue(deferred.visible)
        deferred.close()
        deferred.attach(minimized: false)
        XCTAssertFalse(deferred.visible)
        deferred.show()
        XCTAssertTrue(deferred.visible)
    }
}
