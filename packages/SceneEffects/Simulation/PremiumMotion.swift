import Foundation
import LoomGeometry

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

    package static let tapDuration = 0.25
    package static let gradient = (offset: CGPoint(x: -0.35, y: 0.35), duration: 4.5)
    package static let gold: [UInt32] = [0xe57d02, 0xf09903, 0xf9b004, 0xfdd219]

    package static func spring(speed: CGFloat?) -> (stiffness: CGFloat, damping: CGFloat, scale: Double, speed: CGFloat) {
        (21, 5.8, speed == nil ? 0.8 : 0.75, speed ?? 0)
    }

    package static func shimmer(coin: Bool, reduced: Bool) -> (offset: CGPoint, duration: Double, cycle: (start: Double, delay: Double, period: Double))? {
        guard !reduced else { return nil }
        return (CGPoint(x: -1.6, y: 0), 0.9, (1, coin ? 1.1 : 0.6, coin ? 4 : 3))
    }

    package static func coinMaterial(name: String?, business: Bool) -> (metalness: CGFloat, hidden: Bool?) {
        let logo = name == "Business" || name == "Affiliate"
        return (logo || name == "Plane" ? 0.1 : 0.3, logo ? name != (business ? "Business" : "Affiliate") : nil)
    }

    package static func particles(burst: Bool) -> (speed: CGFloat, rate: CGFloat, lifetime: CGFloat) {
        burst ? (2.2, 4.5, 2) : (1.65, 1.2, 4)
    }
}

package enum PremiumParticleScene: String {
    case swirl, lightspeed, badge

    package init?(_ name: String) {
        switch name {
        case "premiumScene:dataRain", "premiumScene:swirlStars": self = .swirl
        case "premiumScene:fasterStars": self = .lightspeed
        case "premiumScene:badgeStars": self = .badge
        default: return nil
        }
    }

    package var nodes: [String] { self == .badge ? ["particles_left", "particles_right"] : ["particles"] }
    package var opacity: CGFloat { self == .lightspeed ? 0.4 : 0.6 }
}

package struct PremiumStarSpeed {
    package struct Transition {
        package let speed: (from: Double, to: Double, final: Double)
        package let stretch: (from: Double, to: Double)
        package let duration: Double
    }

    private var requested = false
    private var playing = false

    package init() {}

    package mutating func update(active: Bool? = nil, reduced: Bool, ready: Bool = true) -> Transition? {
        if let active { requested = active }
        guard ready else { return nil }
        let next = requested && !reduced
        guard next != playing else { return nil }
        playing = next
        if next { return Transition(speed: (1, 1.8, 3), stretch: (0.05, 0.3), duration: 0.8) }
        return Transition(speed: (3, 1, 1), stretch: (0.3, 0.05), duration: reduced ? 0 : 0.35)
    }
}

package struct PremiumScenePlayback {
    private var ready = false
    private var started = false

    package init() {}

    package mutating func shouldStart(rendered: Bool, reduced: Bool) -> Bool {
        ready = ready || rendered
        guard ready, !reduced, !started else { return false }
        started = true
        return true
    }
}
