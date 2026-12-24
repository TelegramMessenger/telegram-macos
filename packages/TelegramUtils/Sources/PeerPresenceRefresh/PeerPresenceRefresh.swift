import Foundation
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
        return hoursAgoRefreshTimeout(elapsed: elapsed, relativeTo: timestamp)
    case .recently:
        let activeUntil = Int32(clamping: Int64(presence.lastActivity) - Int64(timeDifference) + 30)
        return activeUntil >= timestamp ? Double(Int64(activeUntil) - Int64(timestamp) + 1) : .infinity
    case .none, .lastWeek, .lastMonth:
        return .infinity
    }
}

/// The hours are counted until midnight. From then on the text has the time of yesterday, and after one more day the date.
private func hoursAgoRefreshTimeout(elapsed: Int64, relativeTo timestamp: Int32) -> Double {
    let calendar = Calendar.current
    let now = Date(timeIntervalSince1970: Double(timestamp))
    let seen = now.addingTimeInterval(-Double(elapsed))
    let today = calendar.startOfDay(for: now)
    guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today), seen >= yesterday,
          let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return .infinity }
    let untilTomorrow = tomorrow.timeIntervalSince(now) + 1
    return seen < today ? untilTomorrow : min(untilTomorrow, Double(3601 - elapsed % 3600))
}
