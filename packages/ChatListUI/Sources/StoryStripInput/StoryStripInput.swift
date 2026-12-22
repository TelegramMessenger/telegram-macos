import Foundation

package enum StoryRevealAxis {
    case horizontal
    case vertical
}

package enum StoryStripPhase: Equatable {
    case none, mayBegin, began, changed, ended, cancelled, other
}

package enum StoryStripScrollRoute: Equatable {
    case forward
    case native
    case scrollHorizontally(CGFloat)
    case composePull(distance: CGFloat, open: Bool)
    case ignore
}

package struct StoryStripScrollRouter {
    package private(set) var axis: StoryRevealAxis?
    private var nativeUntil: Double = -.greatestFiniteMagnitude
    private var ownsGesture = false
    private var composePull: ComposePull?

    private enum ComposePull {
        case tracking(CGFloat)
        case opened
    }

    private static let composeReleaseDistance: CGFloat = 70
    private static let composeOpenDistance: CGFloat = 85

    package static let nativeTail: Double = 0.3
    package static let wheelLineWidth: CGFloat = 10

    package init() {}

    package static func wheelOffset(current: CGFloat, delta: CGFloat, limit: CGFloat) -> CGFloat? {
        let target = min(max(0, current - delta * wheelLineWidth), max(0, limit))
        return target == current ? nil : target
    }

    package mutating func route(phase: StoryStripPhase, momentum: StoryStripPhase, dx: CGFloat, dy: CGFloat, precise: Bool, expanded: Bool, time: Double, composeAtLeadingEdge: Bool = false) -> StoryStripScrollRoute {
        let route = decide(phase: phase, momentum: momentum, dx: dx, dy: dy, precise: precise, expanded: expanded, time: time)
        let pull = routeComposePull(phase: phase, momentum: momentum, dx: dx, precise: precise, expanded: expanded, atLeadingEdge: composeAtLeadingEdge)
        if phase == .ended || phase == .cancelled { ownsGesture = false }
        return pull ?? route
    }

    private mutating func routeComposePull(phase: StoryStripPhase, momentum: StoryStripPhase, dx: CGFloat, precise: Bool, expanded: Bool, atLeadingEdge: Bool) -> StoryStripScrollRoute? {
        if phase == .mayBegin || phase == .began { composePull = nil }
        let lostGesture = phase != .none && (!ownsGesture || axis != .horizontal)
        if !expanded || !atLeadingEdge || phase == .cancelled || lostGesture {
            guard composePull != nil else { return nil }
            composePull = nil
            return .composePull(distance: 0, open: false)
        }
        if phase == .ended, let composePull {
            self.composePull = nil
            if case let .tracking(distance) = composePull { return .composePull(distance: 0, open: distance >= Self.composeReleaseDistance) }
            return .composePull(distance: 0, open: false)
        }
        guard precise, momentum == .none, phase == .began || phase == .changed else { return nil }

        let distance: CGFloat
        switch composePull {
        case let .tracking(current): distance = max(0, current + dx)
        case .opened: return .composePull(distance: 0, open: false)
        case nil where dx > 0: distance = dx
        case nil: return nil
        }
        if distance >= Self.composeOpenDistance {
            composePull = .opened
            return .composePull(distance: 0, open: true)
        }
        composePull = .tracking(distance)
        return .composePull(distance: distance, open: false)
    }

    private mutating func decide(phase: StoryStripPhase, momentum: StoryStripPhase, dx: CGFloat, dy: CGFloat, precise: Bool, expanded: Bool, time: Double) -> StoryStripScrollRoute {
        if phase == .began || phase == .mayBegin {
            axis = nil
            ownsGesture = true
        }
        if axis == .horizontal, time > nativeUntil {
            axis = nil
            ownsGesture = false
        }
        if phase == .mayBegin { return .forward }
        let isWheel = phase == .none && momentum == .none
        let axis: StoryRevealAxis
        if isWheel {
            if dx == 0 && dy == 0 { return .ignore }
            axis = abs(dx) > abs(dy) ? .horizontal : .vertical
            if axis == .vertical, expanded, !precise { return .scrollHorizontally(dy) }
        } else if let current = self.axis {
            axis = current
        } else if dx == 0 && dy == 0 {
            if phase == .began || phase == .ended || phase == .cancelled || momentum != .none { return .forward }
            return .ignore
        } else {
            axis = abs(dx) > abs(dy) ? .horizontal : .vertical
            if axis == .horizontal, !ownsGesture { return .forward }
            self.axis = axis
        }
        if axis == .vertical || !expanded { return .forward }
        nativeUntil = time + Self.nativeTail
        return .native
    }
}
