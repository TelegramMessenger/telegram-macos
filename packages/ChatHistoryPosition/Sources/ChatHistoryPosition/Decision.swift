public struct Decision {
    public var sequence: UInt64
    public var offsetPx: Px
    public var anchor: DecisionAnchor
    public var motion: Motion
    public var navigation: NavigationCommand
    public var ended: [NavigationEnd]
    public var highlights: [HighlightCommand]
    public var timers: [TimerRequest]
    public var cancelledTimers: [TimerKind]
    public var requests: [AdapterRequest]
    public var mode: ModeSummary
    public var bottomSlackPx: Px
    public var changesGeometry: Bool
    public var removedKeys: [RowKey] = []
    public var appliedIntents: [IntentId]
    public var holdRelease: HoldRelease?
    public var instantReason: InstantReason?
    public var pinFollow: PinFollow?

    public init(sequence: UInt64, offsetPx: Px, anchor: DecisionAnchor = .none, motion: Motion = .instant,
                navigation: NavigationCommand = .none, ended: [NavigationEnd] = [], highlights: [HighlightCommand] = [],
                timers: [TimerRequest] = [], cancelledTimers: [TimerKind] = [], requests: [AdapterRequest] = [],
                mode: ModeSummary = .empty, bottomSlackPx: Px = 0, changesGeometry: Bool = false, appliedIntents: [IntentId] = [],
                holdRelease: HoldRelease? = nil, instantReason: InstantReason? = nil, pinFollow: PinFollow? = nil) {
        self.sequence = sequence
        self.offsetPx = offsetPx
        self.anchor = anchor
        self.motion = motion
        self.navigation = navigation
        self.ended = ended
        self.highlights = highlights
        self.timers = timers
        self.cancelledTimers = cancelledTimers
        self.requests = requests
        self.mode = mode
        self.bottomSlackPx = bottomSlackPx
        self.changesGeometry = changesGeometry
        self.appliedIntents = appliedIntents
        self.holdRelease = holdRelease
        self.instantReason = instantReason
        self.pinFollow = pinFollow
    }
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
