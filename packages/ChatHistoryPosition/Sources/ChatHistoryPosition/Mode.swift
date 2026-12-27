public struct PinTarget: Hashable, Codable {
    public var revealedTrailingPx: Px

    public static let tucked = PinTarget(revealedTrailingPx: 0)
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
    case prompt = 7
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
    public var bottomSlackPx: Px

    public init(kind: ModeKind = .empty, anchor: Anchor? = nil, hold: HoldKind? = nil, pin: PinTarget? = nil,
                navigating: IntentId? = nil, navigationPlacement: Placement? = nil, awaitingWindow: Bool = false,
                tracking: UserInputKind? = nil, bottomSlackPx: Px = 0) {
        self.kind = kind
        self.anchor = anchor
        self.hold = hold
        self.pin = pin
        self.navigating = navigating
        self.navigationPlacement = navigationPlacement
        self.awaitingWindow = awaitingWindow
        self.tracking = tracking
        self.bottomSlackPx = bottomSlackPx
    }

    public static let empty = ModeSummary()
}
