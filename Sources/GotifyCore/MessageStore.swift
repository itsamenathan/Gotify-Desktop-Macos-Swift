import Foundation

/// Serializes message mutations. A refresh incorporates changes made after it began.
public actor MessageStore {
    public struct Refresh: Sendable {
        fileprivate let generation: UInt64
        fileprivate let scope: UUID
        fileprivate let id: UUID
    }
    private var messages: [Int64: Message] = [:]
    private var changes: [Int64: UInt64] = [:]
    private var dates: [Int64: (raw: String?, date: Date?)] = [:]
    private let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private let standard = ISO8601DateFormatter()
    private var generation: UInt64 = 0
    private var scope = UUID()
    private var activeRefresh: UUID?
    private var limit: Int

    public init(limit: Int = 100, initial: [Message] = []) {
        self.limit = min(max(limit, 1), 2000)
        for message in initial { messages[message.id] = message }
        messages = Self.bounded(messages, limit: self.limit)
    }

    public func beginRefresh() -> Refresh {
        let id = UUID()
        activeRefresh = id
        changes.removeAll()
        return Refresh(generation: generation, scope: scope, id: id)
    }

    public func cancelRefresh(_ refresh: Refresh) {
        guard refresh.scope == scope, refresh.id == activeRefresh else { return }
        activeRefresh = nil
        changes.removeAll()
    }

    public func applyRefresh(_ fetched: [Message], started: Refresh) {
        guard started.scope == scope, started.id == activeRefresh else { return }
        var replacement = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for (id, changedAt) in changes where changedAt > started.generation {
            replacement[id] = messages[id]
        }
        messages = replacement
        generation &+= 1
        activeRefresh = nil
        changes.removeAll()
        trim()
    }

    public func currentScope() -> UUID { scope }

    @discardableResult public func insert(_ message: Message, in expectedScope: UUID? = nil) -> Bool {
        guard expectedScope == nil || expectedScope == scope else { return false }
        generation &+= 1
        messages[message.id] = message
        if activeRefresh != nil { changes[message.id] = generation; boundRefreshChanges() }
        trim()
        return true
    }

    public func remove(id: Int64, in expectedScope: UUID? = nil) {
        guard expectedScope == nil || expectedScope == scope else { return }
        generation &+= 1
        messages.removeValue(forKey: id)
        if activeRefresh != nil { changes[id] = generation; boundRefreshChanges() }
    }

    public func reset() {
        scope = UUID()
        generation &+= 1
        activeRefresh = nil
        messages.removeAll()
        dates.removeAll()
        changes.removeAll()
    }

    public func setLimit(_ value: Int) { generation &+= 1; limit = min(max(value, 1), 2000); trim() }
    public func snapshot() -> [Message] {
        dates = dates.filter { messages[$0.key] != nil }
        let dated = messages.values.map { message -> (Message, Date?) in
            if let cached = dates[message.id], cached.raw == message.date {
                return (message, cached.date)
            }
            let date = message.date.flatMap { fractional.date(from: $0) ?? standard.date(from: $0) }
            dates[message.id] = (message.date, date)
            return (message, date)
        }
        return dated.sorted { left, right in
            switch (left.1, right.1) {
            case let (a?, b?) where a != b: return a > b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return left.0.id > right.0.id
            }
        }.map(\.0)
    }
    public func versionedSnapshot() -> (messages: [Message], version: UInt64) { (snapshot(), generation) }

    private func boundRefreshChanges() {
        if changes.count > 10_000 { activeRefresh = nil; changes.removeAll() }
    }

    private func trim() { messages = Self.bounded(messages, limit: limit) }

    private static func bounded(_ input: [Int64: Message], limit: Int) -> [Int64: Message] {
        let budget = 16 * 1024 * 1024
        var bytes = 0
        var kept: [Int64: Message] = [:]
        for message in input.values.sorted(by: { $0.id > $1.id }) {
            let size = message.message.utf8.count + (message.title?.utf8.count ?? 0) + (message.date?.utf8.count ?? 0) + 128
            guard kept.count < limit, size <= budget - bytes else { break }
            kept[message.id] = message
            bytes += size
        }
        return kept
    }
}
