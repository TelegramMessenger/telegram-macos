import Foundation

public struct IntentId: Hashable, Comparable, Codable {
    public let raw: UInt64

    public init(raw: UInt64) {
        self.raw = raw
    }

    public static func < (a: IntentId, b: IntentId) -> Bool {
        a.raw < b.raw
    }
}

public struct Intent: Hashable {
    public let id: IntentId
    public var kind: IntentKind

    public init(id: IntentId, kind: IntentKind) {
        self.id = id
        self.kind = kind
    }
}

public enum IntentKind: Hashable {
    case open(Opening)
    case jump(Jump)
    case goDown
    case toNewest(ToNewest)
    case toOldest(animated: Bool)
    case keepInPlace(RowKey)
    case reveal(RowKey, animated: Bool)
    case promptHold(RowKey, gapPx: Px)
    case ownSend(RowKey)
    case reselect
}

public struct Opening: Hashable {
    public var placement: OpeningPlacement
    public var highlight: HighlightRequest?

    public init(placement: OpeningPlacement, highlight: HighlightRequest? = nil) {
        self.placement = placement
        self.highlight = highlight
    }
}

public enum OpeningPlacement: Hashable {
    case newest
    case unread(divider: RowKey)
    case saved(RowKey, distancePx: Px, order: HistoryOrder)
    case focus(RowKey, FocusRect?)
    case anchorOnly(RowKey)
    case oldest
}

public struct Jump: Hashable {
    public var target: JumpTarget
    public var placement: JumpPlacement
    public var rect: FocusRect?
    public var animated: Bool
    public var highlight: HighlightRequest?
    public var source: JumpSource
    public var skipsWhenFullyVisible: Bool

    public init(target: JumpTarget, placement: JumpPlacement = .center, rect: FocusRect? = nil, animated: Bool = true,
                highlight: HighlightRequest? = nil, source: JumpSource = .other, skipsWhenFullyVisible: Bool = true) {
        self.target = target
        self.placement = placement
        self.rect = rect
        self.animated = animated
        self.highlight = highlight
        self.source = source
        self.skipsWhenFullyVisible = skipsWhenFullyVisible
    }
}

public enum JumpTarget: Hashable {
    case loaded(RowKey)
    case unloaded(HistoryRef)
}

public struct HistoryRef: Hashable, Codable {
    public let raw: UInt64

    public init(raw: UInt64) {
        self.raw = raw
    }
}

public enum JumpPlacement: Hashable {
    case center
    case top(gapPx: Px)
    case minimalVisible
}

public enum JumpSource: Hashable {
    case reply(from: ReturnEntry)
    case quote(from: ReturnEntry)
    case keyboardReply
    case link
    case mention
    case reaction
    case pollVote
    case pinnedBar
    case search
    case date
    case player
    case agent
    case pip
    case summarize
    case returnStack
    case other

    public var returnEntry: ReturnEntry? {
        switch self {
        case .reply(let entry), .quote(let entry):
            return entry
        default:
            return nil
        }
    }
}

public struct ToNewest: Hashable {
    public var animated: Bool
    public var reason: ToNewestReason

    public init(animated: Bool, reason: ToNewestReason) {
        self.animated = animated
        self.reason = reason
    }
}

public enum ToNewestReason: UInt8, Hashable {
    case goDown
    case send
    case reselect
    case other
}

public struct HighlightRequest: Hashable, Codable {
    public var kind: HighlightKind
    public var payload: UInt64

    public init(kind: HighlightKind, payload: UInt64 = 0) {
        self.kind = kind
        self.payload = payload
    }
}

public enum HighlightKind: UInt8, Hashable, Codable {
    case message
    case quote
    case inner
}

public struct ReturnEntry: Hashable, Codable {
    public var key: RowKey
    public var order: HistoryOrder
    public var ref: HistoryRef

    public init(key: RowKey, order: HistoryOrder, ref: HistoryRef) {
        self.key = key
        self.order = order
        self.ref = ref
    }
}
