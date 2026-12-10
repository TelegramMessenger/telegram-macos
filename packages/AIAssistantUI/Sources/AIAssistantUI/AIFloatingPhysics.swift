import Foundation
import CoreGraphics

public struct AIFloatingPhysics: Equatable {
    public static let stiffness: CGFloat = 210
    public static let damping: CGFloat = 15
    public static let stretchStiffness: CGFloat = 340
    public static let stretchDamping: CGFloat = 9
    public static let maxStretch: CGFloat = 0.32
    public static let stretchPerSpeed: CGFloat = 0.00028
    public static let momentum: CGFloat = 0.11

    public var position: CGPoint
    public var velocity: CGVector = .zero
    public var target: CGPoint?
    public var stretch: CGVector = .zero
    public var stretchVelocity: CGVector = .zero
    public private(set) var isDragging = false

    public init(position: CGPoint) {
        self.position = position
    }

    public mutating func beginDrag() {
        isDragging = true
        target = nil
    }

    public mutating func drag(to point: CGPoint, dt: CGFloat) {
        guard dt > 0 else {
            position = point
            return
        }
        let instant = CGVector(dx: (point.x - position.x) / dt, dy: (point.y - position.y) / dt)
        velocity = CGVector(dx: velocity.dx * 0.35 + instant.dx * 0.65, dy: velocity.dy * 0.35 + instant.dy * 0.65)
        position = point
    }

    public mutating func release(in bounds: CGRect, size: CGSize, margin: CGFloat) {
        isDragging = false
        let projected = CGPoint(x: position.x + velocity.dx * AIFloatingPhysics.momentum, y: position.y + velocity.dy * AIFloatingPhysics.momentum)
        target = AIFloatingPhysics.clamp(projected, in: bounds, size: size, margin: margin)
    }

    public mutating func settle(in bounds: CGRect, size: CGSize, margin: CGFloat) {
        let clamped = AIFloatingPhysics.clamp(target ?? position, in: bounds, size: size, margin: margin)
        if clamped != (target ?? position) {
            target = clamped
        }
    }

    public mutating func jolt(_ impulse: CGVector) {
        stretchVelocity.dx += impulse.dx
        stretchVelocity.dy += impulse.dy
    }

    public static func clamp(_ point: CGPoint, in bounds: CGRect, size: CGSize, margin: CGFloat) -> CGPoint {
        let minX = bounds.minX + margin + size.width / 2
        let maxX = bounds.maxX - margin - size.width / 2
        let minY = bounds.minY + margin + size.height / 2
        let maxY = bounds.maxY - margin - size.height / 2
        return CGPoint(x: maxX < minX ? bounds.midX : min(max(point.x, minX), maxX), y: maxY < minY ? bounds.midY : min(max(point.y, minY), maxY))
    }

    public var stretchTarget: CGVector {
        let speed = hypot(velocity.dx, velocity.dy)
        guard speed > 1 else {
            return .zero
        }
        let amount = min(AIFloatingPhysics.maxStretch, speed * AIFloatingPhysics.stretchPerSpeed)
        return CGVector(dx: velocity.dx / speed * amount, dy: velocity.dy / speed * amount)
    }

    @discardableResult
    public mutating func step(dt: CGFloat) -> Bool {
        let dt = min(dt, 1.0 / 30.0)
        if !isDragging, let target {
            let ax = AIFloatingPhysics.stiffness * (target.x - position.x) - AIFloatingPhysics.damping * velocity.dx
            let ay = AIFloatingPhysics.stiffness * (target.y - position.y) - AIFloatingPhysics.damping * velocity.dy
            velocity.dx += ax * dt
            velocity.dy += ay * dt
            position.x += velocity.dx * dt
            position.y += velocity.dy * dt
        } else if isDragging {
            velocity = CGVector(dx: velocity.dx * 0.82, dy: velocity.dy * 0.82)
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
            if let target {
                position = target
            }
            velocity = .zero
            stretch = .zero
            stretchVelocity = .zero
        }
        return !resting
    }

    public var isAtRest: Bool {
        let offset = target.map { hypot($0.x - position.x, $0.y - position.y) } ?? 0
        return offset < 0.3 && hypot(velocity.dx, velocity.dy) < 4 && hypot(stretch.dx, stretch.dy) < 0.002 && hypot(stretchVelocity.dx, stretchVelocity.dy) < 0.02
    }

    public var deformation: (angle: CGFloat, along: CGFloat, across: CGFloat) {
        let amount = hypot(stretch.dx, stretch.dy)
        guard amount > 0.0005 else {
            return (0, 1, 1)
        }
        let along = 1 + amount
        return (atan2(stretch.dy, stretch.dx), along, 1 / sqrt(along))
    }

    public func transform(size: CGSize) -> CGAffineTransform {
        let shape = deformation
        return CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
            .concatenating(CGAffineTransform(rotationAngle: -shape.angle))
            .concatenating(CGAffineTransform(scaleX: shape.along, y: shape.across))
            .concatenating(CGAffineTransform(rotationAngle: shape.angle))
            .concatenating(CGAffineTransform(translationX: size.width / 2, y: size.height / 2))
    }
}

public struct AIFloatingSpring: Equatable {
    public var omega: Double
    public var damping: Double

    public static let position = AIFloatingSpring(omega: 21.0, damping: 0.84)
    public static let width = AIFloatingSpring(omega: 22.5, damping: 0.74)
    public static let height = AIFloatingSpring(omega: 19.0, damping: 0.76)
    public static let roundness = AIFloatingSpring(omega: 15.0, damping: 0.92)
    public static let openness = AIFloatingSpring(omega: 21.0, damping: 1.0)
    public static let collapse = AIFloatingSpring(omega: 23.56, damping: 1.0)

    public func solve(_ t: Double, displacement x0: Double, velocity v0: Double) -> (x: Double, v: Double) {
        if t <= 0 {
            return (x0, v0)
        }
        let w = omega
        let z = damping
        if z < 1.0 - 1e-6 {
            let wd = w * (1.0 - z * z).squareRoot()
            let e = exp(-z * w * t)
            let b = (v0 + z * w * x0) / wd
            let c = cos(wd * t)
            let s = sin(wd * t)
            return (e * (x0 * c + b * s), e * ((b * wd - z * w * x0) * c - (x0 * wd + z * w * b) * s))
        } else if z > 1.0 + 1e-6 {
            let r = w * (z * z - 1.0).squareRoot()
            let r1 = -z * w + r
            let r2 = -z * w - r
            let c2 = (v0 - r1 * x0) / (r2 - r1)
            let c1 = x0 - c2
            let e1 = exp(r1 * t)
            let e2 = exp(r2 * t)
            return (c1 * e1 + c2 * e2, c1 * r1 * e1 + c2 * r2 * e2)
        } else {
            let e = exp(-w * t)
            let b = v0 + w * x0
            return ((x0 + b * t) * e, (b - w * (x0 + b * t)) * e)
        }
    }

    func settlingTime(displacement x0: Double, velocity v0: Double, tolerance: Double) -> Double {
        let step = AIFloatingMorphPlan.step / 4
        var lastOutside: Double = 0
        var t: Double = 0
        while t <= AIFloatingMorphPlan.maximumDuration {
            if abs(solve(t, displacement: x0, velocity: v0).x) > tolerance {
                lastOutside = t
            }
            t += step
        }
        return lastOutside == 0 && abs(x0) <= tolerance ? 0 : min(AIFloatingMorphPlan.maximumDuration, lastOutside + step)
    }
}

public struct AIFloatingMorphState: Equatable {
    public var rect: CGRect
    public var roundness: CGFloat
    public var openness: CGFloat

    public init(rect: CGRect, roundness: CGFloat, openness: CGFloat) {
        self.rect = rect
        self.roundness = roundness
        self.openness = openness
    }

    public init(rect: CGRect, cornerRadius: CGFloat, openness: CGFloat) {
        let half = min(rect.width, rect.height) / 2
        self.init(rect: rect, roundness: half > 0 ? max(0, min(1, cornerRadius / half)) : 0, openness: openness)
    }

    public var cornerRadius: CGFloat {
        return max(0, min(1, roundness)) * min(rect.width, rect.height) / 2
    }

    var values: [Double] {
        return [Double(rect.midX), Double(rect.midY), Double(rect.width), Double(rect.height), Double(roundness), Double(openness)]
    }

    init(values: [Double]) {
        let width = max(1, CGFloat(values[2]))
        let height = max(1, CGFloat(values[3]))
        self.rect = CGRect(x: CGFloat(values[0]) - width / 2, y: CGFloat(values[1]) - height / 2, width: width, height: height)
        self.roundness = CGFloat(values[4])
        self.openness = CGFloat(values[5])
    }
}

public struct AIFloatingMorphPlan {
    public static let step: Double = 1.0 / 120.0
    public static let maximumDuration: Double = 2.0

    public let from: AIFloatingMorphState
    public let to: AIFloatingMorphState
    private let velocity: [Double]
    private let springs: [AIFloatingSpring]
    public let duration: Double

    public init(from: AIFloatingMorphState, to: AIFloatingMorphState, velocity: [Double] = Array(repeating: 0, count: 6), expanding: Bool) {
        self.from = from
        self.to = to
        self.velocity = velocity
        let springs: [AIFloatingSpring] = expanding ? [.position, .position, .width, .height, .roundness, .openness] : Array(repeating: .collapse, count: 6)
        self.springs = springs
        let tolerances: [Double] = [0.2, 0.2, 0.2, 0.2, 0.002, 0.002]
        let a: [Double] = from.values
        let b: [Double] = to.values
        let durations: [Double] = (0 ..< 6).map { (i: Int) -> Double in
            springs[i].settlingTime(displacement: a[i] - b[i], velocity: velocity[i], tolerance: tolerances[i])
        }
        self.duration = durations.max() ?? 0
    }

    public func state(at t: Double) -> AIFloatingMorphState {
        if t >= duration {
            return to
        }
        let a: [Double] = from.values
        let b: [Double] = to.values
        let values: [Double] = (0 ..< 6).map { (i: Int) -> Double in
            b[i] + springs[i].solve(t, displacement: a[i] - b[i], velocity: velocity[i]).x
        }
        return AIFloatingMorphState(values: values)
    }

    public func velocity(at t: Double) -> [Double] {
        if t >= duration {
            return Array(repeating: 0, count: 6)
        }
        let a: [Double] = from.values
        let b: [Double] = to.values
        return (0 ..< 6).map { (i: Int) -> Double in
            springs[i].solve(t, displacement: a[i] - b[i], velocity: velocity[i]).v
        }
    }

    public var times: [Double] {
        guard duration > 0 else {
            return [0]
        }
        let count = max(1, Int((duration / AIFloatingMorphPlan.step).rounded(.up)))
        return (0 ... count).map { min(duration, Double($0) * AIFloatingMorphPlan.step) }
    }

    public static func smoothstep(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    public static func contentOpacity(_ openness: CGFloat) -> CGFloat {
        return smoothstep(0.35, 0.9, openness)
    }

    public static func iconOpacity(_ openness: CGFloat) -> CGFloat {
        return 1 - smoothstep(0.04, 0.4, openness)
    }

    public static func duckOpacity(_ openness: CGFloat) -> CGFloat {
        return 1 - smoothstep(0.02, 0.3, openness)
    }

    public static func duckScale(_ openness: CGFloat) -> CGFloat {
        return 1 - 0.32 * smoothstep(0, 0.35, openness)
    }

    public static func glassOpacity(_ openness: CGFloat) -> CGFloat {
        return smoothstep(0, 0.2, openness)
    }

    public static func fill(_ content: CGSize, into size: CGSize) -> (scale: CGFloat, origin: CGPoint) {
        guard content.width > 0, content.height > 0 else {
            return (1, .zero)
        }
        let scale = max(size.width / content.width, size.height / content.height)
        return (scale, CGPoint(x: (size.width - content.width * scale) / 2, y: (size.height - content.height * scale) / 2))
    }
}
