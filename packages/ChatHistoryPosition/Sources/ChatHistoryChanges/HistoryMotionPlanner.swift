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

public enum HistoryMotionPlanner {
    @inlinable
    public static func plan<ID: Hashable>(_ changes: HistoryChanges<ID>, viewport: HistoryChangeViewport<ID>, context: HistoryMotionContext<ID>) -> HistoryMotionPlan<ID> {
        var input: [UInt64] = []
        var output = [UInt64](repeating: 0, count: 128)
        var idToCode: [ID: UInt64] = [:]
        var codeToId: [ID] = []
        return ChangesCodec.plan(sessionId: 0, changes: changes, viewport: viewport, context: context,
                                 input: &input, output: &output, idToCode: &idToCode, codeToId: &codeToId)
    }

    public static func ids<ID: Hashable>(of event: HistoryChangeEvent<ID>) -> [ID] {
        switch event {
        case let .appendedAtBottom(ids, _), let .ownSendStarted(ids), let .ownSendCompleted(ids), let .ownSendFailed(ids),
             let .insertedAbove(ids), let .insertedBelow(ids), let .inserted(ids, _), let .deleted(ids, _), let .moved(ids):
            return ids
        case let .edited(id, _), let .resized(id, _), let .attributesChanged(id, _):
            return [id]
        case let .regrouped(removed, inserted, _), let .dateHeaderChanged(removed, inserted):
            return removed + inserted
        case let .replaced(old, new, _):
            return [old, new]
        case .windowReplaced:
            return []
        }
    }
}
