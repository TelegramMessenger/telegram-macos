import TelegramCore

public func userPresenceStringRefreshTimeout(_ presence: TelegramUserPresence, timeDifference: Int32, relativeTo timestamp: Int32) -> Double {
    switch presence.status {
    case let .present(statusTimestamp):
        guard statusTimestamp != .max else { return .infinity }
        let remaining = Int64(statusTimestamp) - Int64(timeDifference) - Int64(timestamp)
        if remaining >= 0 { return Double(max(1, remaining)) }
        let elapsed = -remaining
        if elapsed < 30 { return Double(31 - elapsed) }
        if elapsed < 3600 { return Double(61 - elapsed % 60) }
        return .infinity
    case .recently:
        let activeUntil = Int32(clamping: Int64(presence.lastActivity) - Int64(timeDifference) + 30)
        return activeUntil >= timestamp ? Double(Int64(activeUntil) - Int64(timestamp) + 1) : .infinity
    case .none, .lastWeek, .lastMonth:
        return .infinity
    }
}
