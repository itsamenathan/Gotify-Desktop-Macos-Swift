import Foundation

/// One writer coordinates reconciliation and storage for both inboxes.
@MainActor public final class MessageSync {
    private let store = MessageStore()
    private let cache: CacheFile
    private var displayed: UInt64 = 0
    private var seen = SeenMessageIDs()
    private var pending = Set<Int64>()
    private var scheduled: Task<Void, Never>?
    private var writing: Task<Void, Never>?
    private var dirty = false
    public var publish: ([Message], Set<Int64>) -> Void = { _, _ in }
    public var failed: () -> Void = {}

    public init(cache: CacheFile) { self.cache = cache }

    public func restore(limit: Int) async throws {
        await store.setLimit(limit)
        let saved = try await cache.read()
        let ticket = await store.beginRefresh()
        await store.applyRefresh(saved, started: ticket)
        seen = SeenMessageIDs(initial: saved.map(\.id))
        await commit(persist: false)
    }

    public func reset() async {
        pending.removeAll()
        seen = SeenMessageIDs()
        await store.reset()
        await commit()
    }

    public func resize(_ limit: Int) async {
        await store.setLimit(limit)
        await commit()
    }

    public func refresh(fetch: () async throws -> [Message], current: () -> Bool) async throws {
        let ticket = await store.beginRefresh()
        do {
            let result = try await fetch()
            guard current(), !Task.isCancelled else {
                await store.cancelRefresh(ticket)
                return
            }
            await store.applyRefresh(result, started: ticket)
            await commit()
        } catch {
            await store.cancelRefresh(ticket)
            throw error
        }
    }

    public func receive(_ message: Message, current: () -> Bool) async -> Bool {
        let scope = await store.currentScope()
        guard current(), await store.insert(message, in: scope), current() else { return false }
        let fresh = seen.insert(message.id)
        if fresh { pending.insert(message.id) }
        dirty = true
        if pending.count >= 128 {
            await flush()
        } else if scheduled == nil {
            scheduled = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                await self?.flush()
            }
        }
        return fresh && current()
    }

    public func delete(_ id: Int64, remote: () async throws -> Void) async throws {
        let scope = await store.currentScope()
        try await remote()
        await store.remove(id: id, in: scope)
        await commit()
    }

    public func flush() async {
        scheduled?.cancel()
        scheduled = nil
        while let active = writing { await active.value }
        guard dirty else { return }
        await commit()
    }

    private func commit(persist: Bool = true) async {
        while let active = writing { await active.value }
        dirty = false
        let arrivals = pending
        pending.removeAll()
        let task = Task {
            await self.writeSnapshot(arrivals, persist: persist)
            self.writing = nil
        }
        writing = task
        await task.value
    }

    private func writeSnapshot(_ arrivals: Set<Int64>, persist: Bool) async {
        let snapshot = await store.versionedSnapshot()
        guard snapshot.version >= displayed else { return }
        displayed = snapshot.version
        publish(snapshot.messages, arrivals)
        guard persist else { return }
        do { try await cache.write(snapshot.messages, version: snapshot.version) }
        catch { failed() }
    }
}
