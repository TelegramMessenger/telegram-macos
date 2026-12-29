public struct Decision {
    public var sequence: UInt64
    public var offsetPx: Px
    public var anchor: DecisionAnchor = .none
    public var motion: Motion = .instant
    public var navigation: NavigationCommand = .none
    public var ended: [NavigationEnd] = []
    public var highlights: [HighlightCommand] = []
    public var timers: [TimerRequest] = []
    public var cancelledTimers: [TimerKind] = []
    public var requests: [AdapterRequest] = []
    public var mode: ModeSummary = .empty
    public var bottomSlackPx: Px = 0
    public var changesGeometry: Bool = false
    public var appliedIntents: [IntentId] = []
    public var holdRelease: HoldRelease?
    public var instantReason: InstantReason?
    public var pinFollow: PinFollow?
}

public struct PinFollow: Hashable {
    public var fromOffsetPx: Px
    public var held: ScreenAnchor
    public var curve: MotionCurve
}

public enum HoldRelease: UInt8, Hashable, Codable {
    case userInput
    case newerIntent
    case heldRowDeleted
    case promptSlackExhausted = 7
    case yieldAtNewestEdge
}

public enum InstantReason: UInt8, Hashable, Codable {
    case openingFrameZero
    case instantPlacement
    case reflow
    case viewportHeight
    case scale
    case hidden
    case reducedMotion
}

public enum DecisionAnchor: Hashable {
    case none
    case edge(PinTarget)
    case point(ScreenAnchor)
}

public enum Motion: Hashable {
    case instant
    case animated(MotionCurve)
}

public enum NavigationCommand: Hashable {
    case none
    case start(NavigationStart)
    case retarget(NavigationRetarget)
    case cancel(IntentId)
}

public struct NavigationStart: Hashable {
    public var id: IntentId
    public var targetOffsetPx: Px
    public var style: NavigationStyle
    public var curve: MotionCurve
    public var towardNewestEdge: Bool

    public init(id: IntentId, targetOffsetPx: Px, style: NavigationStyle, curve: MotionCurve, towardNewestEdge: Bool) {
        self.id = id
        self.targetOffsetPx = targetOffsetPx
        self.style = style
        self.curve = curve
        self.towardNewestEdge = towardNewestEdge
    }
}

public enum NavigationStyle: UInt8, Hashable {
    case auto
    case carousel
}

public struct NavigationRetarget: Hashable {
    public var id: IntentId
    public var targetOffsetPx: Px
    public var minimumRemaining: Double
    public var towardNewestEdge: Bool
}

public struct NavigationEnd: Hashable {
    public var id: IntentId
    public var landed: Bool
    public var reason: NavigationEndReason
}

public enum NavigationEndReason: UInt8, Hashable {
    case landed
    case noMotion
    case userInput
    case superseded
    case targetDeleted
    case missing
    case cancelled
    case dropped = 8
}

public struct HighlightStart: Hashable {
    public var key: RowKey
    public var id: IntentId
    public var startedAt: PositionTime
    public var request: HighlightRequest
    public var duration: Double
}

public enum HighlightCommand: Hashable {
    case start(HighlightStart)
    case moved(from: RowKey, to: RowKey, id: IntentId)
    case fadeOut(key: RowKey, id: IntentId, from: PositionTime, duration: Double)
    case clear(key: RowKey, id: IntentId)
}

public enum WindowTarget: Hashable {
    case around(HistoryRef)
    case newest
    case oldest
}

public enum ToastKind: UInt8, Hashable {
    case messageNotFound
    case quoteNotFound
}

public enum AdapterRequest: Hashable {
    case loadPage(PageDirection)
    case loadWindow(WindowTarget, for: IntentId)
    case cancelWindow(IntentId)
    case progress(IntentId, visible: Bool)
    case toast(ToastKind)
    case flight(RowKey, allowed: Bool)
}
