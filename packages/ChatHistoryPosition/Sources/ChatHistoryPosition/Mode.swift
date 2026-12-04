import Foundation

public enum Mode: Hashable {
    case empty
    case pinned(PinTarget)
    case held(Hold)
    case reading(Anchor)
}

public struct PinTarget: Hashable, Codable {
    public var revealedTrailingPx: Px

    public init(revealedTrailingPx: Px) {
        self.revealedTrailingPx = revealedTrailingPx
    }

    public static let tucked = PinTarget(revealedTrailingPx: 0)
}

public struct Hold: Hashable {
    public var anchor: Anchor
    public var reason: HoldReason
    public var yieldsAtNewestEdge: Bool
    public var allowsBottomSlack: Bool

    public init(anchor: Anchor, reason: HoldReason, yieldsAtNewestEdge: Bool, allowsBottomSlack: Bool) {
        self.anchor = anchor
        self.reason = reason
        self.yieldsAtNewestEdge = yieldsAtNewestEdge
        self.allowsBottomSlack = allowsBottomSlack
    }
}

public enum HoldReason: Hashable {
    case opening(IntentId, OpeningKind)
    case jump(IntentId)
    case lock(LockId, LockKind)
    case prompt(IntentId)
}

public enum OpeningKind: UInt8, Hashable, Codable {
    case unread
    case saved
    case focus
    case anchorOnly
    case oldest
}

public enum ModeKind: UInt8, Hashable, Codable {
    case empty
    case pinned
    case held
    case reading
}

public enum HoldKind: UInt8, Hashable, Codable {
    case openingUnread
    case openingSaved
    case openingFocus
    case openingAnchorOnly
    case openingOldest
    case jump
    case lockHard
    case prompt
}

public struct ModeSummary: Hashable, Codable {
    public var kind: ModeKind
    public var anchor: Anchor?
    public var hold: HoldKind?
    public var pin: PinTarget?
    public var navigating: IntentId?
    public var navigationPlacement: Placement?
    public var awaitingWindow: Bool
    public var tracking: UserInputKind?
    public var softLock: LockId?
    public var bottomSlackPx: Px

    public init(kind: ModeKind = .empty, anchor: Anchor? = nil, hold: HoldKind? = nil, pin: PinTarget? = nil,
                navigating: IntentId? = nil, navigationPlacement: Placement? = nil, awaitingWindow: Bool = false,
                tracking: UserInputKind? = nil, softLock: LockId? = nil, bottomSlackPx: Px = 0) {
        self.kind = kind
        self.anchor = anchor
        self.hold = hold
        self.pin = pin
        self.navigating = navigating
        self.navigationPlacement = navigationPlacement
        self.awaitingWindow = awaitingWindow
        self.tracking = tracking
        self.softLock = softLock
        self.bottomSlackPx = bottomSlackPx
    }

    public static let empty = ModeSummary()
}
