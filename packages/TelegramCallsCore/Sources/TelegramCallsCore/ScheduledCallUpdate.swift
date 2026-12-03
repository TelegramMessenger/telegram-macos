import Foundation

enum ScheduledCallUpdateAction: Equatable {
    case join
    case updateSummary
    case none
}

func scheduledCallUpdateAction(serverScheduleTimestamp: Int32?, isScheduledStarted: Bool) -> ScheduledCallUpdateAction {
    if isScheduledStarted {
        return .none
    }
    return serverScheduleTimestamp == nil ? .join : .updateSummary
}
