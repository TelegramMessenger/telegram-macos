import Foundation

public struct DotSpringSpec: Equatable {
    public var duration: Float
    public var bounce: Float

    public init(_ duration: Float, _ bounce: Float) {
        self.duration = duration
        self.bounce = bounce
    }

    public var omega: Float {
        2 * Float.pi / max(duration, 0.01)
    }

    public var zeta: Float {
        if bounce >= 0 {
            return max(1 - bounce, 0)
        }
        return 1 / max(1 + bounce, 0.01)
    }

    public static let reducedFade = DotSpringSpec(0.16, 0)
}

public struct DotSpring: Equatable {
    static let criticalDampingTolerance: Float = 1e-4

    public var x: Float
    public var v: Float
    public var target: Float

    public init(x: Float, v: Float, target: Float) {
        self.x = x
        self.v = v
        self.target = target
    }

    public static func at(_ x: Float) -> DotSpring {
        DotSpring(x: x, v: 0, target: x)
    }

    public mutating func jump(_ x: Float) {
        self.x = x
        v = 0
        target = x
    }

    public mutating func step(to target: Float, _ spec: DotSpringSpec, _ dt: Float) {
        self.target = target
        step(spec, dt)
    }

    mutating func step(_ spec: DotSpringSpec, _ dt: Float) {
        if dt <= 0 || !dt.isFinite {
            return
        }
        let omega = spec.omega
        let zeta = spec.zeta
        let x0 = x - target
        let v0 = v
        if zeta < 1 - Self.criticalDampingTolerance {
            let decay = zeta * omega
            let omegaD = omega * (1 - zeta * zeta).squareRoot()
            let e = exp(-decay * dt)
            let s = sin(omegaD * dt)
            let c = cos(omegaD * dt)
            let sinOverD = s / omegaD
            x = target + e * (x0 * (c + decay * sinOverD) + v0 * sinOverD)
            v = e * (-x0 * omega * omega * sinOverD + v0 * (c - decay * sinOverD))
        } else if zeta > 1 + Self.criticalDampingTolerance {
            let root = (zeta * zeta - 1).squareRoot()
            let rootSum = zeta + root
            let slowRoot = -omega / rootSum
            let fastRoot = -omega * rootSum
            let denom = slowRoot - fastRoot
            let slowExp = exp(slowRoot * dt)
            let fastExp = exp(fastRoot * dt)
            let p00 = (-fastRoot * slowExp + slowRoot * fastExp) / denom
            let p01 = (slowExp - fastExp) / denom
            let p10 = slowRoot * fastRoot * (fastExp - slowExp) / denom
            let p11 = (slowRoot * slowExp - fastRoot * fastExp) / denom
            x = target + p00 * x0 + p01 * v0
            v = p10 * x0 + p11 * v0
        } else {
            let e = exp(-omega * dt)
            let c = v0 + omega * x0
            x = target + (x0 + c * dt) * e
            v = (v0 - omega * c * dt) * e
        }
    }
}
