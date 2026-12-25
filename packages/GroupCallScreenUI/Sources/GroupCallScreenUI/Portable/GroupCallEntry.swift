enum GroupCallEntry {
    case join
    case leaveCurrentCall
    case askToLeaveCurrentCall

    init<Call: Equatable>(current: Call?, agreedToLeave: Call?) {
        self = current == nil ? .join : current == agreedToLeave ? .leaveCurrentCall : .askToLeaveCurrentCall
    }
}
