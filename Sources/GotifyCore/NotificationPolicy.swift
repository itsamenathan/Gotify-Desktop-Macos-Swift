import Foundation

public enum NotificationPause: Codable, Equatable, Sendable {
    case none
    case until(Date)
    case indefinitely

    public func active(at date: Date) -> Bool {
        switch self {
        case .none: return false
        case .until(let deadline): return date < deadline
        case .indefinitely: return true
        }
    }
}

public struct NotificationPolicy: Sendable {
    public var minimumPriority: Int
    public var pause: NotificationPause
    public var quietHoursEnabled: Bool
    public var quietStart: Int
    public var quietEnd: Int

    public init(minimumPriority: Int = 0, pause: NotificationPause = .none, quietHoursEnabled: Bool = false, quietStart: Int = 22, quietEnd: Int = 7) {
        self.minimumPriority = min(max(minimumPriority, 0), 10)
        self.pause = pause
        self.quietHoursEnabled = quietHoursEnabled
        self.quietStart = min(max(quietStart, 0), 23)
        self.quietEnd = min(max(quietEnd, 0), 23)
    }

    public func allows(priority: Int, at date: Date, calendar: Calendar = .current) -> Bool {
        guard priority >= minimumPriority, !pause.active(at: date) else { return false }
        guard quietHoursEnabled, quietStart != quietEnd else { return true }
        let hour = calendar.component(.hour, from: date)
        if quietStart < quietEnd { return !(quietStart..<quietEnd).contains(hour) }
        return !(hour >= quietStart || hour < quietEnd)
    }
}
