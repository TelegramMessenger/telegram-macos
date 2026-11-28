import Foundation
import TelegramCore

func hangUpMakesCallRemovable(_ state: CallSessionState?, isOutgoing: Bool, hasCallContext: Bool) -> Bool {
    guard let state else {
        return false
    }
    if case .terminated = state {
        return true
    }
    return isOutgoing && !hasCallContext
}

func terminationKeepsCallForRecall(_ reason: CallSessionTerminationReason, hangUpRequested: Bool) -> Bool {
    return reason.recall && !hangUpRequested
}

public func callSlot<T: AnyObject>(_ current: T?, removing owner: T) -> T? {
    return current === owner ? nil : current
}
