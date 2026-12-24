import Foundation

package enum AIFloatingScrollPolicy {
    package enum Route: Equatable {
        case keep
        case forward
        case passThrough
    }

    package static let hold: TimeInterval = 0.35

    package static func route(overPanel: Bool, pressing: Bool, ownWindowBelow: Bool) -> Route {
        if overPanel || pressing {
            return .keep
        }
        return ownWindowBelow ? .forward : .passThrough
    }

    package static func holding(until: TimeInterval?, now: TimeInterval) -> Bool {
        guard let until else {
            return false
        }
        return now < until
    }

    package static func extended(until: TimeInterval?, now: TimeInterval) -> TimeInterval? {
        guard holding(until: until, now: now) else {
            return until
        }
        return now + hold
    }
}
