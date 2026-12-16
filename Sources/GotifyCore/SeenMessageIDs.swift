import Foundation

/// Bounded duplicate suppression for stream events, independent of refresh results.
public struct SeenMessageIDs {
    private let capacity: Int
    private var values: Set<Int64> = []
    private var order: [Int64] = []
    private var next = 0
    public init(initial: [Int64] = [], capacity: Int = 4000) {
        self.capacity = max(1, capacity)
        for id in initial { _ = insert(id) }
    }
    @discardableResult public mutating func insert(_ id: Int64) -> Bool {
        guard values.insert(id).inserted else { return false }
        if order.count < capacity { order.append(id) }
        else {
            values.remove(order[next])
            order[next] = id
            next = (next + 1) % capacity
        }
        return true
    }
}
