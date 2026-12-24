import Foundation

package struct NewsScrollSpeed {
    private static let rest: TimeInterval = 0.12
    private static let momentum: CGFloat = 300

    private var velocity: CGFloat = 0
    private var last: (time: TimeInterval, offset: CGFloat)?

    package init() {}

    package var sampledAt: TimeInterval? { last?.time }

    package mutating func sample(_ offset: CGFloat, at now: TimeInterval) {
        if let last, now > last.time {
            let instant = (offset - last.offset) / CGFloat(now - last.time)
            velocity = now - last.time > Self.rest ? instant : velocity * 0.5 + instant * 0.5
        }
        last = (now, offset)
    }

    package mutating func shift(by distance: CGFloat) { last?.offset += distance }

    package func velocity(at now: TimeInterval) -> CGFloat {
        guard let last, now - last.time < Self.rest else { return 0 }
        return velocity
    }

    package func hasMomentum(at now: TimeInterval) -> Bool { abs(velocity(at: now)) > Self.momentum }
}

package struct NewsListPacing {
    private static let frameInterval: TimeInterval = 1.0 / 60.0
    private static let idleShare: TimeInterval = 1.5

    package var settlesAt: TimeInterval = 0
    private var republishCost: TimeInterval = 0
    private var republishedAt: TimeInterval = 0
    package var fillCost: TimeInterval = 0

    package init() {}

    package mutating func settle(until time: TimeInterval) { settlesAt = max(settlesAt, time) }

    package mutating func republished(from start: TimeInterval, to end: TimeInterval) {
        republishedAt = end
        republishCost = end - start
    }

    package func republishDelay(at now: TimeInterval) -> TimeInterval {
        max(republishedAt + max(Self.frameInterval, republishCost * Self.idleShare), settlesAt) - now
    }

    package func fillDelay(at now: TimeInterval) -> TimeInterval {
        max(Self.frameInterval, fillCost * Self.idleShare, settlesAt - now)
    }
}

package enum NewsListEdge { case top, bottom }

package struct NewsListEdges {
    private static let interval: TimeInterval = 0.05
    private var reachedAt: TimeInterval = 0

    package init() {}

    package mutating func reached(from old: CGFloat, to new: CGFloat, shown: NSRange, count: Int, at now: TimeInterval) -> NewsListEdge? {
        guard shown.location != NSNotFound else { return nil }
        let required = count / 6
        let edge: NewsListEdge? = (new > old && count - (shown.location + shown.length) <= required) ? .bottom : (new < old && shown.location <= required ? .top : nil)
        guard let edge, now - reachedAt >= Self.interval else { return nil }
        reachedAt = now
        return edge
    }
}
