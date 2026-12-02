import Foundation

public enum HistoryMotionTiming: UInt8, Hashable {
    case easeOut
    case spring
}

public struct HistoryMotionCurve: Hashable {
    public var duration: Double
    public var timing: HistoryMotionTiming

    public init(duration: Double, timing: HistoryMotionTiming) {
        self.duration = duration
        self.timing = timing
    }

    public static let rows = HistoryMotionCurve(duration: 0.2, timing: .easeOut)
}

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
    public var curve: HistoryMotionCurve

    public init(event: HistoryChangeEvent<ID>, style: HistoryMotionStyle, curve: HistoryMotionCurve = .rows) {
        self.event = event
        self.style = style
        self.curve = curve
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

    public var movesRows: Bool {
        slides || resizes || !enter.isEmpty || !exit.isEmpty
    }

    public func style(of event: HistoryChangeEvent<ID>) -> HistoryMotionStyle? {
        policies.first { $0.event == event }?.style
    }
}

public enum HistoryMotionPlanner {
    public static func plan<ID: Hashable>(_ changes: HistoryChanges<ID>, viewport: HistoryChangeViewport<ID>, context: HistoryMotionContext<ID>) -> HistoryMotionPlan<ID> {
        var plan = HistoryMotionPlan<ID>()
        let quiet = context.suppression != .none
        for event in changes.events {
            let style = quiet ? quietStyle(event, viewport: viewport, context: context) : self.style(event, viewport: viewport, context: context)
            plan.policies.append(HistoryMotionPolicy(event: event, style: style))
            guard !quiet else {
                if style == .counter {
                    plan.hiddenArrivals.append(contentsOf: ids(of: event))
                }
                continue
            }
            apply(style, event: event, to: &plan, context: context)
        }
        return plan
    }

    static func quietStyle<ID: Hashable>(_ event: HistoryChangeEvent<ID>, viewport: HistoryChangeViewport<ID>, context: HistoryMotionContext<ID>) -> HistoryMotionStyle {
        switch event {
        case .appendedAtBottom(let ids, _):
            if context.suppression == .navigation, !ids.contains(where: context.visibleAfter) {
                return .counter
            }
            return .none
        default:
            return .none
        }
    }

    static func style<ID: Hashable>(_ event: HistoryChangeEvent<ID>, viewport: HistoryChangeViewport<ID>, context: HistoryMotionContext<ID>) -> HistoryMotionStyle {
        switch event {
        case let .appendedAtBottom(ids, direction):
            return arrivalStyle(ids, own: false, outgoing: direction == .outgoing, viewport: viewport, context: context)
        case let .ownSendStarted(ids):
            return arrivalStyle(ids, own: true, outgoing: true, viewport: viewport, context: context)
        case .ownSendCompleted, .ownSendFailed, .attributesChanged:
            return .none
        case _ where !context.animatesChanges:
            return .none
        case .insertedAbove, .insertedBelow, .windowReplaced:
            return .none
        case let .inserted(ids, location):
            return location == .visible || ids.contains(where: context.visibleAfter) ? .fadeIn : .none
        case let .deleted(_, location):
            return location == .visible ? .collapse : .none
        case let .edited(id, location), let .resized(id, location):
            return location == .visible || context.visibleAfter(id) ? .resizeInPlace : .none
        case let .regrouped(_, inserted, location):
            return location == .visible || inserted.contains(where: context.visibleAfter) ? .crossfade : .none
        case let .replaced(_, new, location):
            return location == .visible || context.visibleAfter(new) ? .crossfade : .none
        case let .dateHeaderChanged(removed, inserted):
            let shown = inserted.contains(where: context.visibleAfter) || removed.contains(where: viewport.visible.contains)
            return shown ? .fadeIn : .none
        case let .moved(ids):
            return ids.contains(where: context.visibleAfter) || ids.contains(where: viewport.visible.contains) ? .resizeInPlace : .none
        }
    }

    static func arrivalStyle<ID: Hashable>(_ ids: [ID], own: Bool, outgoing: Bool, viewport: HistoryChangeViewport<ID>, context: HistoryMotionContext<ID>) -> HistoryMotionStyle {
        if context.engineFollows {
            return .follow
        }
        let shown = ids.contains(where: context.visibleAfter)
        if viewport.following {
            if shown {
                return own || outgoing ? .riseFromComposer : .slideFromBelow
            }
            return .counter
        }
        return shown ? .fadeIn : .counter
    }

    static func apply<ID: Hashable>(_ style: HistoryMotionStyle, event: HistoryChangeEvent<ID>, to plan: inout HistoryMotionPlan<ID>, context: HistoryMotionContext<ID>) {
        let ids = self.ids(of: event)
        switch style {
        case .none:
            break
        case .counter:
            plan.hiddenArrivals.append(contentsOf: ids)
        case .follow:
            plan.follows = true
            plan.slides = true
            for id in ids {
                plan.enter[id] = .fade
            }
        case .slideFromBelow, .riseFromComposer:
            var distance: Double = 0
            for id in ids {
                distance += context.height(id)
            }
            if style == .riseFromComposer {
                distance += context.composerGap
            }
            for id in ids {
                plan.enter[id] = style == .riseFromComposer ? .rise(distance) : .slide(distance)
            }
            plan.slides = true
        case .fadeIn:
            if case let .dateHeaderChanged(removed, _) = event {
                for id in removed {
                    plan.exit.insert(id)
                }
            }
            for id in ids where context.visibleAfter(id) {
                plan.enter[id] = plan.enter[id] ?? .fade
            }
            plan.slides = true
        case .collapse:
            for id in ids {
                plan.exit.insert(id)
            }
            plan.slides = true
        case .resizeInPlace:
            plan.slides = true
            plan.resizes = true
            for id in ids {
                plan.reshaped.insert(id)
            }
        case .crossfade:
            plan.slides = true
            plan.resizes = true
            if case let .replaced(old, new, _) = event {
                plan.exit.insert(old)
                plan.enter[new] = .fade
            } else if case let .regrouped(removed, inserted, _) = event {
                for id in removed {
                    plan.exit.insert(id)
                }
                for id in inserted where context.visibleAfter(id) {
                    plan.enter[id] = .fade
                }
            }
        }
    }

    public static func ids<ID: Hashable>(of event: HistoryChangeEvent<ID>) -> [ID] {
        switch event {
        case let .appendedAtBottom(ids, _), let .ownSendStarted(ids), let .ownSendCompleted(ids), let .ownSendFailed(ids),
             let .insertedAbove(ids), let .insertedBelow(ids), let .inserted(ids, _), let .deleted(ids, _), let .moved(ids):
            return ids
        case let .edited(id, _), let .resized(id, _), let .attributesChanged(id, _):
            return [id]
        case let .regrouped(removed, inserted, _):
            return removed + inserted
        case let .dateHeaderChanged(removed, inserted):
            return removed + inserted
        case let .replaced(old, new, _):
            return [old, new]
        case .windowReplaced:
            return []
        }
    }
}
