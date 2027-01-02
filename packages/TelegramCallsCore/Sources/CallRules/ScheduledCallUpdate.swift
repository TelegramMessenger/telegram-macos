
package enum ScheduledCallUpdateAction: UInt8 {
    case join
    case updateSummary
    case none
}

package func scheduledCallUpdateAction(serverScheduleTimestamp: Int32?, isScheduledStarted: Bool) -> ScheduledCallUpdateAction {
    let answer = callRule(84, [serverScheduleTimestamp == nil ? 0 : 1, isScheduledStarted ? 1 : 0])
    return ScheduledCallUpdateAction(rawValue: answer[0])!
}
