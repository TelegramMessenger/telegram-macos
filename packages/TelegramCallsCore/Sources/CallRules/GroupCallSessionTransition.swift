package enum GroupCallSessionPhase: Equatable {
    case requesting
    case active(scheduled: Bool)
    case established

    fileprivate var rule: UInt8 {
        switch self {
        case .requesting: 0
        case let .active(scheduled): scheduled ? 2 : 1
        case .established: 3
        }
    }
}

package struct GroupCallSessionTransition {
    package enum PostTransition: UInt8 {
        case none
        case established
        case scheduledActive
    }

    package let wantsJoin: Bool
    package let resetsConnectingState: Bool
    package let postTransition: PostTransition

    package init(previous: GroupCallSessionPhase, next: GroupCallSessionPhase) {
        let answer = callRule(79, [previous.rule, next.rule])
        self.wantsJoin = answer[0] == 1
        self.resetsConnectingState = answer[1] == 1
        self.postTransition = PostTransition(rawValue: answer[2])!
    }
}
