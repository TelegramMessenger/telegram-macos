
package enum ScheduledCallUpdateAction: Equatable {
    case join
    case updateSummary
    case none
}

package func scheduledCallUpdateAction(serverScheduleTimestamp: Int32?, isScheduledStarted: Bool) -> ScheduledCallUpdateAction {
    if isScheduledStarted {
        return .none
    }
    return serverScheduleTimestamp == nil ? .join : .updateSummary
}
