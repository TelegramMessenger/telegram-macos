import Foundation

public enum LoomServerClock {
    static func now(_ timeDifference: TimeInterval, local: TimeInterval = Date().timeIntervalSince1970) -> TimeInterval {
        local + timeDifference
    }

    public static func giftIsLocked(until unlock: Int32?, now: TimeInterval) -> Bool {
        guard let unlock else { return false }
        return Double(unlock) > now
    }

    public static func boostIsReady(cooldownUntil: Int32?, now: TimeInterval) -> Bool {
        Double(cooldownUntil ?? 0) <= now
    }

    public static func giveawayDates(now: TimeInterval, longestPeriod: Int) -> (initial: Int, longest: Int) {
        let start = Int(now)
        return (start + min(longestPeriod, 3 * 24 * 60 * 60), start + longestPeriod)
    }
}

public extension LoomAppDataAccountHooks {
    var serverNow: TimeInterval {
        LoomServerClock.now(context?.timeDifference ?? 0)
    }
}
