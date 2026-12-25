import Foundation

package struct NewsReadingMotion {
    package enum Step: Equatable { case hold, stop, run, place(CGFloat) }

    private enum Course {
        case ease(from: CGFloat, to: CGFloat, start: TimeInterval, duration: Double)
        case track(to: CGFloat)
    }

    private static let reach: CGFloat = 0.25
    private static let followTime: Double = 0.07
    private static let directionStep: CGFloat = 2
    private static let userMove: CGFloat = 1
    private static let longestFrame: Double = 0.05

    package var placed: CGFloat?
    private var course: Course?
    private var steppedAt: TimeInterval = 0
    private var direction: CGFloat = 0
    private var directionAnchor: CGFloat?

    package init() {}

    package mutating func begin(at now: TimeInterval) { steppedAt = now }
    package mutating func stop() { course = nil }
    package func isMoved(to offset: CGFloat) -> Bool { abs(offset - (placed ?? -.greatestFiniteMagnitude)) > Self.userMove }

    package mutating func move(to target: CGFloat, from offset: CGFloat, height: CGFloat, duration: Double, at now: TimeInterval) -> Step {
        direction = 0
        directionAnchor = nil
        guard duration > 0, abs(target - offset) > Self.reach else {
            course = nil
            return .place(target)
        }
        let from = abs(target - offset) > height ? (target > offset ? target - height : target + height) : offset
        placed = offset
        course = .ease(from: from, to: target, start: now, duration: duration)
        return .run
    }

    package mutating func track(to target: CGFloat, from offset: CGFloat, height: CGFloat, animated: Bool, at now: TimeInterval) -> Step {
        if let anchor = directionAnchor {
            if abs(target - anchor) >= Self.directionStep {
                direction = target > anchor ? 1 : -1
                directionAnchor = target
            }
        } else {
            directionAnchor = target
        }
        if case let .ease(from, _, start, duration)? = course, now < start + duration {
            course = .ease(from: from, to: target, start: start, duration: duration)
            return .hold
        }
        guard abs(target - offset) > Self.reach else {
            guard case .track? = course else { return .hold }
            course = nil
            return .stop
        }
        guard abs(target - offset) < height, animated else {
            course = nil
            return .place(target)
        }
        if course == nil { placed = offset }
        course = .track(to: target)
        return .run
    }

    package func kept(at offset: CGFloat) -> CGFloat { offset - (placed ?? offset) }

    package mutating func listMoved(by shift: CGFloat, residual: CGFloat, at offset: CGFloat) -> CGFloat? {
        if case let .ease(from, to, start, duration)? = course {
            course = .ease(from: from + shift, to: to + shift, start: start, duration: duration)
        }
        guard abs(residual) > 0.5 else {
            placed = offset
            return nil
        }
        return offset + residual
    }

    package mutating func step(at time: TimeInterval, offset: CGFloat, isHeld: Bool, isAttached: Bool, follow: () -> CGFloat?) -> (offset: CGFloat?, runs: Bool) {
        guard let course else { return (nil, false) }
        let elapsed = min(Self.longestFrame, max(0, time - steppedAt))
        steppedAt = time
        if isHeld { return (nil, true) }
        let shifted = placed.map { offset - $0 } ?? 0
        switch course {
        case var .ease(from, to, start, duration):
            if abs(shifted) > 0.5 {
                from += shifted
                to += shifted
                self.course = .ease(from: from, to: to, start: start, duration: duration)
            }
            let progress = CGFloat(min(1, max(0, (time - start) / duration)))
            let eased = progress * progress * (3 - 2 * progress)
            if progress >= 1 { self.course = nil }
            return (from + (to - from) * eased, progress < 1)
        case var .track(to):
            guard isAttached else {
                self.course = nil
                return (nil, false)
            }
            if let target = follow() {
                to = target
            } else if abs(shifted) > 0.5 {
                to += shifted
            }
            self.course = .track(to: to)
            var next = abs(to - offset) <= Self.reach ? to : offset + (to - offset) * CGFloat(1 - exp(-elapsed / Self.followTime))
            if direction != 0, (next - offset) * direction < 0, abs(to - offset) < Self.directionStep * 2 { next = offset }
            if next == to || next == offset { self.course = nil }
            return (next, self.course != nil)
        }
    }
}
