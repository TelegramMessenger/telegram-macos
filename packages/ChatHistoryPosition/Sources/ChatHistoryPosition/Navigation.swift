import Foundation

enum AwaitedPlacement: Hashable {
    case jump(Jump)
    case newestEdge(LandingMode)
    case oldestEdge
}

enum NavigationPhase: Hashable {
    case awaitingWindow(since: PositionTime, target: WindowTarget, placement: AwaitedPlacement)
    case gliding(startedAt: PositionTime, lastAimAt: PositionTime)
}

enum LandingMode: Hashable {
    case heldStrict(HoldReason)
    case pinned
    case reading
    case prompt(IntentId)
}

struct NavigationState {
    let id: IntentId
    var placement: Placement
    var phase: NavigationPhase
    var landing: LandingMode
    var highlight: HighlightRequest?
    var targetLost: Bool
    var progressShown: Bool

    var isGliding: Bool {
        if case .gliding = phase { return true }
        return false
    }

    var isAwaiting: Bool {
        if case .awaitingWindow = phase { return true }
        return false
    }
}

struct TrackingState {
    var kind: UserInputKind
    var serial: UInt64
    var startedAt: PositionTime
    var pinnedNewestKey: RowKey?
    var pinnedNewestBottomPx: Px?
    var pinReleased: Bool
}

struct SoftLock {
    var id: LockId
    var anchor: Anchor
}

struct TrackedPoints {
    var instant: Anchor?
    var mode: Anchor?
    var softLock: Anchor?
    var viewport: Anchor?
    var navigationKey: RowKey?
    var navigationLost = false
    var pinNewestKey: RowKey?
    var handedOver = false
    var modeHandedOver = false
    var instantHandedOver = false
    var instantFollowsMode = false
    var instantIsEdge = false
    var lockedRowChangedByUser = false
    var lockedRowChanged = false
}
