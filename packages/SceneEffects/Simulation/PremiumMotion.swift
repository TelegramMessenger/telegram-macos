import Foundation

package enum PremiumMotion {
    package static func tap(offset: CGFloat, width: CGFloat, frameWidth: CGFloat) -> CGFloat? {
        guard abs(offset) * frameWidth / max(1, width) <= 60 else { return nil }
        return offset > 0 ? 0.6 : -0.6
    }

    package static func drag(_ translation: CGPoint) -> CGFloat {
        hypot(translation.x, translation.y) * .pi / 180
    }

    package static func release(angle: CGFloat, velocity: CGFloat) -> (reset: Bool, burst: Bool) {
        (abs(angle) < .pi / 2 && abs(velocity) < 200, abs(velocity) > 600)
    }

    package static func spin(from: CGFloat, velocity: CGFloat?, reset: Bool, mirror: Bool) -> (angle: CGFloat, speed: CGFloat) {
        let reverse = ((velocity ?? 0) < -200) != mirror
        let angle: CGFloat = reset ? 0 : (reverse ? -2 : 2) * .pi
        guard let velocity else { return (angle, 1.7) }
        let degrees = abs(angle - from) * 180 / .pi
        guard velocity.isFinite, degrees.isFinite, degrees > 0 else { return (angle, 0) }
        return (angle, min(100, abs(velocity) / degrees))
    }
}
