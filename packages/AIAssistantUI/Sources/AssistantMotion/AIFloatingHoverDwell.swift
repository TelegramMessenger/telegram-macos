import Foundation

package struct AIFloatingHoverDwell {
    package enum Phase: Equatable {
        case waiting
        case highlighted
        case armed
    }

    private static let movementTolerance: CGFloat = 6
    private static let focusDelay: TimeInterval = 0.15
    private static let armDelay: TimeInterval = 0.5

    package let origin: CGPoint
    package let since: TimeInterval

    package init(origin: CGPoint, since: TimeInterval) {
        self.origin = origin
        self.since = since
    }

    package func phase(at point: CGPoint, now: TimeInterval, allowsMovement: Bool) -> Phase? {
        guard allowsMovement || hypot(point.x - origin.x, point.y - origin.y) <= Self.movementTolerance else {
            return nil
        }
        let elapsed = now - since
        if elapsed >= Self.armDelay {
            return .armed
        }
        if elapsed >= Self.focusDelay {
            return .highlighted
        }
        return .waiting
    }
}
