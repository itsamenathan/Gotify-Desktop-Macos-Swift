import Foundation

public struct Inbox: Codable, Equatable, Sendable {
    public var indicators = false
    public var unread: Set<Int64> = []
    public var rules: [Int64: Int] = [:]
    public static let muted = -1
    public init() {}

    public mutating func reconcile(_ messages: [Message], arriving: Int64? = nil) {
        guard indicators else { unread.removeAll(); return }
        if let arriving { unread.insert(arriving) }
        unread.formIntersection(messages.map(\.id))
    }

    public func threshold(for app: Int64, default minimum: Int) -> Int? {
        guard let value = rules[app] else { return minimum }
        return value == Self.muted ? nil : value
    }
}

extension Message {
    public func matches(_ query: String, application: String) -> Bool {
        query.isEmpty || application.localizedStandardContains(query)
            || title?.localizedStandardContains(query) == true || message.localizedStandardContains(query)
    }
}

extension Inbox {
    public func matching(_ messages: [Message], application: Int64?, unreadOnly: Bool,
                         query: String, names: [Int64: String]) -> [Message] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return messages.filter {
            (application == nil || $0.appid == application) &&
            (!unreadOnly || !indicators || unread.contains($0.id)) &&
            $0.matches(term, application: names[$0.appid] ?? "Application \($0.appid)")
        }
    }

    public mutating func markRead(_ messages: [Message]) { unread.subtract(messages.map(\.id)) }

    public func allowsNotification(_ message: Message, at date: Date, defaults: UserDefaults) -> Bool {
        guard let minimum = threshold(for: message.appid, default: defaults.integer(forKey: "minimumPriority")) else { return false }
        let value = defaults.double(forKey: "pauseUntil")
        let pause: NotificationPause = value < 0 ? .indefinitely : (value > 0 ? .until(Date(timeIntervalSince1970: value)) : .none)
        return NotificationPolicy(minimumPriority: minimum, pause: pause,
            quietHoursEnabled: defaults.bool(forKey: "quietEnabled"),
            quietStart: defaults.object(forKey: "quietStart") as? Int ?? 22,
            quietEnd: defaults.object(forKey: "quietEnd") as? Int ?? 7)
            .allows(priority: message.priority ?? 0, at: date)
    }
}
