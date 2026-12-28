import TelegramRust

public func countNicePercent(votes: [Int], total: Int) -> [Int] {
    guard !votes.isEmpty, total > 0 else { return [Int](repeating: 0, count: votes.count) }
    var result = [Int](repeating: 0, count: votes.count)
    let rawTotal = UInt64(bitPattern: Int64(total))
    _ = telegram_poll_rules_nice_percent(rawTotal, votes, votes.count * 8, &result, result.count * 8)
    return result
}
