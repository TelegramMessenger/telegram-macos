import Foundation
import PlatformServices

package struct AIFloatingPhysics: Equatable {
    package struct Vector: Equatable {
        package var dx: CGFloat
        package var dy: CGFloat
        package static let zero = Vector(dx: 0, dy: 0)
        package var length: CGFloat { hypot(dx, dy) }

        package init(dx: CGFloat, dy: CGFloat) {
            self.dx = dx
            self.dy = dy
        }
    }

    static let stiffness: CGFloat = 210
    static let damping: CGFloat = 15
    static let stretchStiffness: CGFloat = 340
    static let stretchDamping: CGFloat = 9
    static let maxStretch: CGFloat = 0.32
    static let stretchPerSpeed: CGFloat = 0.00028
    static let momentum: CGFloat = 0.11

    package var position: CGPoint
    package var velocity: Vector = .zero
    package var target: CGPoint?
    package var stretch: Vector = .zero
    var stretchVelocity: Vector = .zero
    private(set) var isDragging = false

    package init(position: CGPoint) {
        self.position = position
    }

    package mutating func beginDrag() {
        isDragging = true
        target = nil
        velocity = .zero
    }

    package mutating func drag(to point: CGPoint, dt: CGFloat) {
        if dt > 0 {
            let instant = Vector(dx: (point.x - position.x) / dt, dy: (point.y - position.y) / dt)
            velocity = Vector(dx: velocity.dx * 0.35 + instant.dx * 0.65, dy: velocity.dy * 0.35 + instant.dy * 0.65)
        }
        position = point
    }

    package mutating func release(in bounds: CGRect, size: CGSize, margin: CGFloat) {
        isDragging = false
        let projected = CGPoint(x: position.x + velocity.dx * AIFloatingPhysics.momentum, y: position.y + velocity.dy * AIFloatingPhysics.momentum)
        target = AIFloatingPhysics.clamp(projected, in: bounds, size: size, margin: margin)
    }

    package mutating func settle(in bounds: CGRect, size: CGSize, margin: CGFloat) {
        let clamped = AIFloatingPhysics.clamp(target ?? position, in: bounds, size: size, margin: margin)
        if !NSEqualPoints(clamped, target ?? position) {
            target = clamped
        }
    }

    package mutating func jolt(_ impulse: Vector) {
        stretchVelocity.dx += impulse.dx
        stretchVelocity.dy += impulse.dy
    }

    static func clamp(_ point: CGPoint, in bounds: CGRect, size: CGSize, margin: CGFloat) -> CGPoint {
        let minX = NSMinX(bounds) + margin + size.width / 2
        let maxX = NSMaxX(bounds) - margin - size.width / 2
        let minY = NSMinY(bounds) + margin + size.height / 2
        let maxY = NSMaxY(bounds) - margin - size.height / 2
        return CGPoint(x: maxX < minX ? NSMidX(bounds) : min(max(point.x, minX), maxX), y: maxY < minY ? NSMidY(bounds) : min(max(point.y, minY), maxY))
    }

    var stretchTarget: Vector {
        let speed = velocity.length
        guard speed > 1 else { return .zero }
        let amount = min(AIFloatingPhysics.maxStretch, speed * AIFloatingPhysics.stretchPerSpeed)
        return Vector(dx: velocity.dx / speed * amount, dy: velocity.dy / speed * amount)
    }

    @discardableResult
    package mutating func step(dt: CGFloat) -> Bool {
        let dt = min(dt, 1.0 / 30.0)
        if !isDragging, let target {
            let ax = AIFloatingPhysics.stiffness * (target.x - position.x) - AIFloatingPhysics.damping * velocity.dx
            let ay = AIFloatingPhysics.stiffness * (target.y - position.y) - AIFloatingPhysics.damping * velocity.dy
            velocity.dx += ax * dt
            velocity.dy += ay * dt
            position.x += velocity.dx * dt
            position.y += velocity.dy * dt
        } else if isDragging {
            velocity = Vector(dx: velocity.dx * 0.82, dy: velocity.dy * 0.82)
        }
        let goal = stretchTarget
        let sx = AIFloatingPhysics.stretchStiffness * (goal.dx - stretch.dx) - AIFloatingPhysics.stretchDamping * stretchVelocity.dx
        let sy = AIFloatingPhysics.stretchStiffness * (goal.dy - stretch.dy) - AIFloatingPhysics.stretchDamping * stretchVelocity.dy
        stretchVelocity.dx += sx * dt
        stretchVelocity.dy += sy * dt
        stretch.dx += stretchVelocity.dx * dt
        stretch.dy += stretchVelocity.dy * dt
        let resting = !isDragging && isAtRest
        if resting {
            position = target ?? position
            velocity = .zero
            stretch = .zero
            stretchVelocity = .zero
        }
        return !resting
    }

    var isAtRest: Bool {
        let offset = target.map { hypot($0.x - position.x, $0.y - position.y) } ?? 0
        return offset < 0.3 && velocity.length < 4 && stretch.length < 0.002 && stretchVelocity.length < 0.02
    }

    package var deformation: (angle: CGFloat, along: CGFloat, across: CGFloat) {
        let amount = stretch.length
        guard amount > 0.0005 else { return (0, 1, 1) }
        let along = 1 + amount
        return (atan2(stretch.dy, stretch.dx), along, 1 / sqrt(along))
    }

    package static func == (lhs: AIFloatingPhysics, rhs: AIFloatingPhysics) -> Bool {
        NSEqualPoints(lhs.position, rhs.position) && lhs.velocity == rhs.velocity && lhs.target.matches(rhs.target) && lhs.stretch == rhs.stretch
            && lhs.stretchVelocity == rhs.stretchVelocity && lhs.isDragging == rhs.isDragging
    }
}
