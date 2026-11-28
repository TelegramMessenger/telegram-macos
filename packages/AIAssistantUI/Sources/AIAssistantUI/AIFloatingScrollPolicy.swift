import Foundation
import QuartzCore

enum AIFloatingScrollPolicy {
    enum Route: Equatable {
        case keep
        case forward
        case passThrough
    }

    static let hold: CFTimeInterval = 0.35

    static func route(overPanel: Bool, pressing: Bool, ownWindowBelow: Bool) -> Route {
        if overPanel || pressing {
            return .keep
        }
        return ownWindowBelow ? .forward : .passThrough
    }

    static func holding(until: CFTimeInterval?, now: CFTimeInterval) -> Bool {
        guard let until else {
            return false
        }
        return now < until
    }

    static func extended(until: CFTimeInterval?, now: CFTimeInterval) -> CFTimeInterval? {
        guard holding(until: until, now: now) else {
            return until
        }
        return now + hold
    }
}
