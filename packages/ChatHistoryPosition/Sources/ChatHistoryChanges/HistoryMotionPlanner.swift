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
        var plan = HistoryMotionPlan<ID>()
        plan.policies.reserveCapacity(changes.events.count)
        for event in changes.events {
            let style = self.style(event, viewport: viewport, context: context)
            plan.policies.append(HistoryMotionPolicy(event: event, style: style))
            apply(style, event: event, to: &plan, context: context, events: changes.events)
        }
        return plan
    }

    @inlinable
    static func style<ID: Hashable>(_ event: HistoryChangeEvent<ID>, viewport: HistoryChangeViewport<ID>, context: HistoryMotionContext<ID>) -> HistoryMotionStyle {
        if context.suppression != .none {
            if context.suppression == .navigation, case .appendedAtBottom(let ids, _) = event,
               !ids.contains(where: context.visibleAfter) {
                return .counter
            }
            return .none
        }
        switch event {
        case let .appendedAtBottom(ids, direction):
            return arrivalStyle(ids, outgoing: direction == .outgoing, viewport: viewport, context: context)
        case let .ownSendStarted(ids):
            return arrivalStyle(ids, outgoing: true, viewport: viewport, context: context)
        case .ownSendCompleted, .ownSendFailed, .attributesChanged, .insertedAbove, .insertedBelow, .windowReplaced:
            return .none
        case _ where !context.animatesChanges:
            return .none
        case let .inserted(ids, location):
            return location == .visible || ids.contains(where: context.visibleAfter) ? .fadeIn : .none
        case let .deleted(_, location):
            return location == .visible ? .collapse : .none
        case let .edited(id, location), let .resized(id, location):
            return location == .visible || context.visibleAfter(id) ? .resizeInPlace : .none
        case let .regrouped(removed, inserted, location):
            if removed.isEmpty, inserted.count == 1, location == .visible {
                return .resizeInPlace
            }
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

    @inlinable
    static func arrivalStyle<ID: Hashable>(_ ids: [ID], outgoing: Bool, viewport: HistoryChangeViewport<ID>, context: HistoryMotionContext<ID>) -> HistoryMotionStyle {
        if context.engineFollows {
            return .follow
        }
        let shown = ids.contains(where: context.visibleAfter)
        guard shown else { return .counter }
        guard viewport.following else { return .fadeIn }
        return outgoing ? .riseFromComposer : .slideFromBelow
    }

    @inlinable
    static func apply<ID: Hashable>(_ style: HistoryMotionStyle, event: HistoryChangeEvent<ID>, to plan: inout HistoryMotionPlan<ID>, context: HistoryMotionContext<ID>, events: [HistoryChangeEvent<ID>]) {
        switch style {
        case .none:
            return
        case .counter:
            plan.hiddenArrivals.append(contentsOf: ids(of: event))
            return
        case .follow:
            plan.follows = true
            for id in ids(of: event) {
                plan.enter[id] = .fade
            }
        case .slideFromBelow, .riseFromComposer:
            let ids = self.ids(of: event)
            let distance = ids.reduce(0.0) { $0 + context.height($1) }
            let enter: HistoryEnter = style == .riseFromComposer ? .rise(distance + context.composerGap) : .slide(distance)
            for id in ids { plan.enter[id] = enter }
        case .fadeIn:
            if case let .dateHeaderChanged(removed, _) = event {
                plan.exit.formUnion(removed)
            }
            for id in ids(of: event) where context.visibleAfter(id) {
                plan.enter[id] = plan.enter[id] ?? .fade
            }
        case .collapse:
            plan.exit.formUnion(ids(of: event))
        case .resizeInPlace:
            if !plan.resizes, plan.policies.count < events.count {
                let followingResizes = events.dropFirst(plan.policies.count).prefix { next in
                    switch next {
                    case .edited(_, .visible), .resized(_, .visible):
                        return true
                    default:
                        return false
                    }
                }
                if !followingResizes.isEmpty {
                    plan.reshaped.reserveCapacity(1 + followingResizes.count)
                }
            }
            plan.resizes = true
            switch event {
            case let .edited(id, _), let .resized(id, _):
                plan.reshaped.insert(id)
            default:
                plan.reshaped.formUnion(ids(of: event))
            }
        case .crossfade:
            plan.resizes = true
            if case let .replaced(old, new, _) = event {
                plan.exit.insert(old)
                plan.enter[new] = .fade
            } else if case let .regrouped(removed, inserted, _) = event {
                plan.exit.formUnion(removed)
                for id in inserted where context.visibleAfter(id) {
                    plan.enter[id] = .fade
                }
            }
        }
        plan.slides = true
    }

    @inlinable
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
