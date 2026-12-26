import Foundation

public struct MorphSpring: Equatable {
    public let omega: Double
    public let damping: Double

    public static let position = MorphSpring(omega: 21.0, damping: 0.84)
    public static let width = MorphSpring(omega: 22.5, damping: 0.74)
    public static let height = MorphSpring(omega: 19.0, damping: 0.76)
    public static let roundness = MorphSpring(omega: 15.0, damping: 0.92)
    public static let openness = MorphSpring(omega: 21.0, damping: 1.0)
    public static let collapse = MorphSpring(omega: 23.56, damping: 1.0)

    public init(omega: Double, damping: Double) { (self.omega, self.damping) = (omega, damping) }

    public func solve(_ t: Double, displacement x0: Double, velocity v0: Double) -> (x: Double, v: Double) {
        guard t > 0 else { return (x0, v0) }
        let w = omega, z = damping
        if z < 1.0 - 1e-6 {
            let wd = w * (1.0 - z * z).squareRoot(), e = exp(-z * w * t), b = (v0 + z * w * x0) / wd, c = cos(wd * t), s = sin(wd * t)
            return (e * (x0 * c + b * s), e * ((b * wd - z * w * x0) * c - (x0 * wd + z * w * b) * s))
        } else if z > 1.0 + 1e-6 {
            let r = w * (z * z - 1.0).squareRoot(), r1 = -z * w + r, r2 = -z * w - r
            let c2 = (v0 - r1 * x0) / (r2 - r1), c1 = x0 - c2, e1 = exp(r1 * t), e2 = exp(r2 * t)
            return (c1 * e1 + c2 * e2, c1 * r1 * e1 + c2 * r2 * e2)
        }
        let e = exp(-w * t), b = v0 + w * x0
        return ((x0 + b * t) * e, (b - w * (x0 + b * t)) * e)
    }

    public func settlingTime(displacement x0: Double, velocity v0: Double, tolerance: Double) -> Double {
        guard x0 != 0 || v0 != 0 else { return 0 }
        let step = MorphPlan.step / 4
        var lastOutside = 0.0, t = 0.0
        while t <= MorphPlan.maximumDuration {
            if abs(solve(t, displacement: x0, velocity: v0).x) > tolerance { lastOutside = t }
            t += step
        }
        return lastOutside == 0 && abs(x0) <= tolerance ? 0 : min(MorphPlan.maximumDuration, lastOutside + step)
    }
}

public struct MorphState: Equatable {
    public var center: CGPoint, size: CGSize
    public var roundness: CGFloat, openness: CGFloat

    public static let zero = MorphState(center: CGPoint(), size: CGSize(), roundness: 0, openness: 0)

    public init(center: CGPoint, size: CGSize, roundness: CGFloat, openness: CGFloat) {
        (self.center, self.size, self.roundness, self.openness) = (center, size, roundness, openness)
    }

    public init(rect: CGRect, cornerRadius: CGFloat, openness: CGFloat) {
        let half = min(rect.size.width, rect.size.height) / 2
        self.init(center: CGPoint(x: NSMidX(rect), y: NSMidY(rect)), size: rect.size, roundness: half > 0 ? max(0, min(1, cornerRadius / half)) : 0, openness: openness)
    }

    init(_ value: (Int) -> Double) {
        self.init(center: CGPoint(x: value(0), y: value(1)), size: CGSize(width: value(2), height: value(3)), roundness: CGFloat(value(4)), openness: CGFloat(value(5)))
    }

    public var rect: CGRect { NSMakeRect(center.x - size.width / 2, center.y - size.height / 2, size.width, size.height) }
    public var cornerRadius: CGFloat { max(0, min(1, roundness)) * min(size.width, size.height) / 2 }
    public static func == (a: MorphState, b: MorphState) -> Bool { a.values == b.values }

    public var values: [Double] { [center.x, center.y, size.width, size.height, roundness, openness].map { Double($0) } }
}

public struct MorphPlan: Equatable {
    public static let step = 1.0 / 120.0, maximumDuration = 2.0

    public let from: MorphState, to: MorphState, duration: Double
    private let target: [Double], displacement: [Double], speed: [Double], springs: [MorphSpring]

    public init(from: MorphState, to: MorphState, velocity: MorphState = .zero, expanding: Bool) {
        let target = to.values, displacement = zip(from.values, target).map { $0 - $1 }, speed = velocity.values
        let springs: [MorphSpring] = expanding ? [.position, .position, .width, .height, .roundness, .openness] : Array(repeating: .collapse, count: 6)
        (self.from, self.to, self.target, self.displacement, self.speed, self.springs) = (from, to, target, displacement, speed, springs)
        duration = springs.indices.map { springs[$0].settlingTime(displacement: displacement[$0], velocity: speed[$0], tolerance: $0 < 4 ? 0.2 : 0.002) }.max() ?? 0
    }

    public func state(at t: Double) -> MorphState {
        guard t > 0 else { return from }
        guard t < duration else { return to }
        var state = MorphState { target[$0] + solve(t, $0).x }
        state.size = CGSize(width: max(1, state.size.width), height: max(1, state.size.height))
        return state
    }

    public func velocity(at t: Double) -> MorphState {
        t < duration ? MorphState { solve(t, $0).v } : .zero
    }

    private func solve(_ t: Double, _ part: Int) -> (x: Double, v: Double) {
        springs[part].solve(t, displacement: displacement[part], velocity: speed[part])
    }

    public var times: [Double] {
        guard duration > 0 else { return [0] }
        return (0 ... max(1, Int((duration / Self.step).rounded(.up)))).map { min(duration, Double($0) * Self.step) }
    }
}
