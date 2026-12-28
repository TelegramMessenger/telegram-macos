public enum HistoryMotionStyle: UInt8, Hashable {
    case none
    case follow
    case slideFromBelow
    case riseFromComposer
    case fadeIn
    case collapse
    case resizeInPlace
    case crossfade
    case counter
}

public struct HistoryMotionPolicy<ID: Hashable>: Hashable {
    public var event: HistoryChangeEvent<ID>
    public var style: HistoryMotionStyle

    public init(event: HistoryChangeEvent<ID>, style: HistoryMotionStyle) {
        self.event = event
        self.style = style
    }
}

public enum HistoryEnter: Hashable {
    case slide(Double)
    case rise(Double)
    case fade
}

public enum HistoryMotionSuppression: UInt8, Hashable {
    case none
    case opening
    case hidden
    case reducedMotion
    case reflow
    case navigation
}

public struct HistoryMotionContext<ID: Hashable> {
    public var suppression: HistoryMotionSuppression
    public var engineFollows: Bool
    public var animatesChanges: Bool
    public var composerGap: Double
    public var visibleAfter: (ID) -> Bool
    public var height: (ID) -> Double

    public init(suppression: HistoryMotionSuppression = .none, engineFollows: Bool = false, animatesChanges: Bool = true, composerGap: Double = 0,
                visibleAfter: @escaping (ID) -> Bool, height: @escaping (ID) -> Double) {
        self.suppression = suppression
        self.engineFollows = engineFollows
        self.animatesChanges = animatesChanges
        self.composerGap = composerGap
        self.visibleAfter = visibleAfter
        self.height = height
    }
}

public struct HistoryMotionPlan<ID: Hashable> {
    public var slides = false
    public var resizes = false
    public var follows = false
    public var enter: [ID: HistoryEnter] = [:]
    public var exit: Set<ID> = []
    public var reshaped: Set<ID> = []
    public var hiddenArrivals: [ID] = []
    public var policies: [HistoryMotionPolicy<ID>] = []

    public init() {}
}
