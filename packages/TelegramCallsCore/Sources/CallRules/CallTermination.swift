import TelegramCore

public struct CallTerminationOutcome: Equatable {
    public let error: CallSessionError?
    public let ratingCallId: CallId?
}

public func callTerminationOutcome(_ state: CallSessionState) -> CallTerminationOutcome? {
    guard case let .terminated(id, reason, _) = state else {
        return nil
    }
    let answer = callRule(77, callSessionBytes(state) + [id == nil ? 0 : 1])
    var error: CallSessionError?
    if answer[0] == 1, case let .error(value) = reason {
        error = value
    }
    return CallTerminationOutcome(error: error, ratingCallId: answer[1] == 1 ? id : nil)
}
