import Foundation

public struct ClientAutolock {
    public static let interval: TimeInterval = 10
    private var checked: Date?

    public init() {}

    public mutating func expired(after timeout: TimeInterval?, idle: TimeInterval, now: Date = Date()) -> Bool {
        let unwatched = checked.map { now.timeIntervalSince($0) } ?? 0
        checked = now
        guard let timeout, timeout > 0 else { return false }
        return max(idle, unwatched) >= timeout
    }

    public mutating func restart() { checked = nil }
}
