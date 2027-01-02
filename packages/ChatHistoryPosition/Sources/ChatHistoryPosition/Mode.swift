public struct PinTarget: Hashable, Codable {
    public var revealedTrailingPx: Px
}

public enum ModeKind: UInt8, Hashable, Codable {
    case empty
    case pinned
    case held
    case reading
}

public enum HoldKind: UInt8, Hashable, Codable {
    case openingUnread = 1
    case openingSaved
    case openingFocus
    case openingAnchorOnly
    case openingOldest
    case jump
    case prompt
}

public struct ModeSummary: Hashable, Codable {
    public var kind: ModeKind = .empty
    public var anchor: Anchor?
    public var hold: HoldKind?
    public var pin: PinTarget?
    public var navigating: IntentId?
    public var navigationPlacement: Placement?
    public var awaitingWindow: Bool = false
    public var tracking: UserInputKind?
    public var bottomSlackPx: Px = 0

    public static let empty = ModeSummary()
}
