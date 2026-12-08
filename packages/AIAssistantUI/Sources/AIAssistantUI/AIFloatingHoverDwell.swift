import CoreGraphics
import Foundation

struct AIFloatingHoverDwell {
    enum Phase: Equatable {
        case waiting
        case highlighted
        case armed
    }

    private static let movementTolerance: CGFloat = 6
    private static let focusDelay: TimeInterval = 0.15
    private static let armDelay: TimeInterval = 0.5

    let origin: CGPoint
    let since: TimeInterval

    func phase(at point: CGPoint, now: TimeInterval, allowsMovement: Bool) -> Phase? {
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
