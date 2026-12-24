package enum GroupCallSessionPhase: Equatable {
    case requesting
    case active(scheduled: Bool)
    case established
}

package struct GroupCallSessionTransition: Equatable {
    package enum PostTransition: Equatable {
        case none
        case established
        case scheduledActive
    }

    package let wantsJoin: Bool
    package let resetsConnectingState: Bool
    package let postTransition: PostTransition

    package init(previous: GroupCallSessionPhase, next: GroupCallSessionPhase) {
        self.wantsJoin = next == .active(scheduled: false) && previous != next
        self.resetsConnectingState = previous != .requesting && next == .requesting
        self.postTransition = switch (previous, next) {
        case (.established, _): .none
        case (_, .established): .established
        case (_, .active(scheduled: true)): .scheduledActive
        default: .none
        }
    }
}
