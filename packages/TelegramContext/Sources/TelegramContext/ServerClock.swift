import Foundation

public enum ServerClock {
    public static func now(timeDifference: TimeInterval, local: TimeInterval = Date().timeIntervalSince1970) -> TimeInterval {
        let time = local + timeDifference
        return time.isFinite ? time : local
    }

    public static func secondsLeft(until moment: TimeInterval, timeDifference: TimeInterval, local: TimeInterval = Date().timeIntervalSince1970) -> TimeInterval {
        max(0, moment - now(timeDifference: timeDifference, local: local))
    }
}

public extension AccountContextProtocol {
    var serverNow: TimeInterval {
        ServerClock.now(timeDifference: timeDifference)
    }
}
