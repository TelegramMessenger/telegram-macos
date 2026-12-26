enum Mode: Hashable {
    case empty
    case pinned(PinTarget)
    case held(Hold)
    case reading(Anchor)

    static func readingOrEmpty(_ anchor: Anchor?) -> Mode {
        anchor.map { .reading($0) } ?? .empty
    }

    func mappingAnchor(_ transform: (Anchor) -> Anchor) -> Mode {
        switch self {
        case .reading(let anchor): return .reading(transform(anchor))
        case .held(var hold):
            hold.anchor = transform(hold.anchor)
            return .held(hold)
        case .empty, .pinned: return self
        }
    }
}

public struct PinTarget: Hashable, Codable {
    public var revealedTrailingPx: Px

    public static let tucked = PinTarget(revealedTrailingPx: 0)
}

struct Hold: Hashable {
    var anchor: Anchor
    var reason: HoldReason
    var yieldsAtNewestEdge: Bool
    var allowsBottomSlack: Bool
}

enum HoldReason: Hashable {
    case opening(IntentId, OpeningKind)
    case jump(IntentId)
    case prompt(IntentId)
}

enum OpeningKind: UInt8, Hashable, Codable {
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
