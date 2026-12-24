import Foundation

enum AIFloatingScrollPolicy {
    enum Route: Equatable {
        case keep
        case forward
        case passThrough
    }

    static let hold: TimeInterval = 0.35

    static func route(overPanel: Bool, pressing: Bool, ownWindowBelow: Bool) -> Route {
        if overPanel || pressing {
            return .keep
        }
        return ownWindowBelow ? .forward : .passThrough
    }

    static func holding(until: TimeInterval?, now: TimeInterval) -> Bool {
        guard let until else {
            return false
        }
        return now < until
    }

    static func extended(until: TimeInterval?, now: TimeInterval) -> TimeInterval? {
        guard holding(until: until, now: now) else {
            return until
        }
        return now + hold
    }
}
