import Foundation
import TelegramCore

public enum IncomingRingingAction: Equatable {
    case present
    case dropAsMissed
    case ignore
}

public func incomingRingingAction(_ id: CallSessionInternalId, hasActiveCall: Bool, activeCallId: CallSessionInternalId?, activeConferenceSourceId: CallSessionInternalId?, presentingId: CallSessionInternalId?) -> IncomingRingingAction {
    if activeCallId == id || activeConferenceSourceId == id || presentingId == id {
        return .ignore
    }
    if hasActiveCall || presentingId != nil {
        return .dropAsMissed
    }
    return .present
}
