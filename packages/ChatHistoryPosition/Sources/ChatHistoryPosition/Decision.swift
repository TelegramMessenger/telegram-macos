import Foundation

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
    public var goDown: GoDownState
    public var expected: ExpectedGeometry
    public var changesGeometry: Bool
    public var appliedIntents: [IntentId]
    public var holdRelease: HoldRelease?
    public var instantReason: InstantReason?
    public var pinFollow: PinFollow?

    public init(sequence: UInt64, offsetPx: Px, anchor: DecisionAnchor = .none, motion: Motion = .instant,
                navigation: NavigationCommand = .none, ended: [NavigationEnd] = [], highlights: [HighlightCommand] = [],
                timers: [TimerRequest] = [], cancelledTimers: [TimerKind] = [], requests: [AdapterRequest] = [],
                mode: ModeSummary = .empty, bottomSlackPx: Px = 0, goDown: GoDownState = .hidden,
                expected: ExpectedGeometry = .empty, changesGeometry: Bool = false, appliedIntents: [IntentId] = [],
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
        self.goDown = goDown
        self.expected = expected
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

    public init(fromOffsetPx: Px, held: ScreenAnchor, curve: MotionCurve) {
        self.fromOffsetPx = fromOffsetPx
        self.held = held
        self.curve = curve
    }
}

public enum HoldRelease: UInt8, Hashable, Codable {
    case userInput
    case newerIntent
    case heldRowDeleted
    case reset
    case unlock
    case lockTimeout
    case expansionApplied
    case promptSlackExhausted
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

    public init(id: IntentId, targetOffsetPx: Px, minimumRemaining: Double, towardNewestEdge: Bool) {
        self.id = id
        self.targetOffsetPx = targetOffsetPx
        self.minimumRemaining = minimumRemaining
        self.towardNewestEdge = towardNewestEdge
    }
}

public struct NavigationEnd: Hashable {
    public var id: IntentId
    public var landed: Bool
    public var reason: NavigationEndReason

    public init(id: IntentId, landed: Bool, reason: NavigationEndReason) {
        self.id = id
        self.landed = landed
        self.reason = reason
    }
}

public enum NavigationEndReason: UInt8, Hashable {
    case landed
    case noMotion
    case userInput
    case superseded
    case targetDeleted
    case missing
    case cancelled
    case reset
    case dropped
}

public struct HighlightStart: Hashable {
    public var key: RowKey
    public var id: IntentId
    public var startedAt: PositionTime
    public var request: HighlightRequest
    public var duration: Double

    public init(key: RowKey, id: IntentId, startedAt: PositionTime, request: HighlightRequest, duration: Double) {
        self.key = key
        self.id = id
        self.startedAt = startedAt
        self.request = request
        self.duration = duration
    }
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

public struct GoDownState: Hashable, Codable {
    public var visible: Bool
    public var hiddenArrivals: Int
    public var returnStackDepth: Int

    public init(visible: Bool, hiddenArrivals: Int, returnStackDepth: Int) {
        self.visible = visible
        self.hiddenArrivals = hiddenArrivals
        self.returnStackDepth = returnStackDepth
    }

    public static let hidden = GoDownState(visible: false, hiddenArrivals: 0, returnStackDepth: 0)
}

public struct ExpectedGeometry: Hashable, Codable {
    public var offsetPx: Px
    public var documentPx: Px
    public var bottomSlackPx: Px
    public var rowCount: Int
    public var firstKey: RowKey?
    public var lastKey: RowKey?
    public var anchorRowTopScreenPx: Px?

    public init(offsetPx: Px, documentPx: Px, bottomSlackPx: Px, rowCount: Int, firstKey: RowKey?, lastKey: RowKey?,
                anchorRowTopScreenPx: Px?) {
        self.offsetPx = offsetPx
        self.documentPx = documentPx
        self.bottomSlackPx = bottomSlackPx
        self.rowCount = rowCount
        self.firstKey = firstKey
        self.lastKey = lastKey
        self.anchorRowTopScreenPx = anchorRowTopScreenPx
    }

    public static let empty = ExpectedGeometry(offsetPx: 0, documentPx: 0, bottomSlackPx: 0, rowCount: 0, firstKey: nil,
                                               lastKey: nil, anchorRowTopScreenPx: nil)
}
