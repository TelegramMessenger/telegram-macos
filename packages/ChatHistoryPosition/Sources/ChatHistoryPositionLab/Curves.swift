import Foundation
import ChatHistoryPosition

public enum PositionCurves {
    public static let easeOutControlPoints = (x1: 0.0, y1: 0.0, x2: Double(Float(0.58)), y2: 1.0)
    public static let navigationControlPoints = (x1: 0.5, y1: Double(Float(1.0) + Float(0.4) / Float(3.0)), x2: 1.0, y2: 1.0)
    public static let easeOutMaxSlope = easeOutControlPoints.y2 / easeOutControlPoints.x2
    public static let navigationMaxSlope = navigationControlPoints.y1 / navigationControlPoints.x1
    public static let scrollSettle = 9.23
    public static let lineScrollPoints = 24.0
    public static let rubberCoefficient = 0.1
    public static let springOmega = 22.54
    public static let focusDuration = 0.5
    public static let focusPeak = 0.5
    public static let supersessionDuration = 0.15

    public static func progress(_ curve: MotionCurve, elapsed: Double) -> Double {
        switch curve {
        case .easeOut(let duration):
            return basic(elapsed: elapsed, duration: duration) { easeOut($0) }
        case .bezier(let x1, let y1, let x2, let y2, let duration):
            return basic(elapsed: elapsed, duration: duration) { min(max(bezier($0, x1, y1, x2, y2), 0), 1) }
        case .spring(let mass, let stiffness, let damping, let duration, let delay):
            let t = max(0, elapsed - delay)
            if t >= duration { return 1 }
            return spring(mass: mass, stiffness: stiffness, damping: damping, initialVelocity: 0, time: t)
        }
    }

    public static func easeOut(_ x: Double) -> Double {
        let p = easeOutControlPoints
        return min(max(bezier(x, p.x1, p.y1, p.x2, p.y2), 0), 1)
    }

    public static func navigation(_ x: Double) -> Double {
        let p = navigationControlPoints
        return min(max(bezier(x, p.x1, p.y1, p.x2, p.y2), 0), 1)
    }

    public static func bezier(_ x: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        func curve(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
            let u = 1 - s
            return 3 * u * u * s * p1 + 3 * u * s * s * p2 + s * s * s
        }
        var lo = 0.0, hi = 1.0
        for _ in 0..<30 {
            let mid = (lo + hi) / 2
            if curve(mid, x1, x2) < x { lo = mid } else { hi = mid }
        }
        return curve((lo + hi) / 2, y1, y2)
    }

    public static func spring(mass m: Double, stiffness k: Double, damping c: Double, initialVelocity v0: Double, time t: Double) -> Double {
        guard m > 0, k > 0 else { return 1 }
        let w0 = (k / m).squareRoot()
        let zeta = c / (2 * (k * m).squareRoot())
        let x: Double
        if zeta < 1 {
            let wd = w0 * (1 - zeta * zeta).squareRoot()
            x = exp(-zeta * w0 * t) * (cos(wd * t) + (zeta * w0 - v0) / wd * sin(wd * t))
        } else {
            x = exp(-w0 * t) * (1 + (w0 - v0) * t)
        }
        return 1 - x
    }

    public static func keyStepCurve(duration: Double = 0.35) -> MotionCurve {
        let omega = scrollSettle / max(0.05, duration)
        return .spring(mass: 1, stiffness: omega * omega, damping: 2 * omega, duration: duration, delay: 0)
    }

    public static func rubber(_ x: Double, dimension d: Double) -> Double {
        guard d > 0, x != 0 else { return 0 }
        let v = (1 - 1 / (abs(x) * rubberCoefficient / d + 1)) * d
        return x < 0 ? -v : v
    }

    public static func unrubber(_ v: Double, dimension d: Double) -> Double {
        guard d > 0, v != 0 else { return 0 }
        let a = min(abs(v), d * 0.999)
        let x = (1 / (1 - a / d) - 1) * d / rubberCoefficient
        return v < 0 ? -x : x
    }

    public static func springBack(from x0: Double, velocity v: Double, time t: Double, omega w: Double = springOmega) -> Double {
        (x0 + (v + w * x0) * t) * exp(-w * t)
    }

    public static func focusSpring(_ t: Double, mass: Double = 3, stiffness: Double = 1000, damping: Double = 500) -> Double {
        let omega = (stiffness / mass).squareRoot()
        let zeta = damping / (2 * (stiffness * mass).squareRoot())
        if zeta > 1 {
            let root = omega * (zeta * zeta - 1).squareRoot()
            let r1 = -zeta * omega + root
            let r2 = -zeta * omega - root
            let c1 = r2 / (r2 - r1)
            let c2 = -r1 / (r2 - r1)
            return 1 - (c1 * exp(r1 * t) + c2 * exp(r2 * t))
        }
        if zeta == 1 {
            return 1 - (1 + omega * t) * exp(-omega * t)
        }
        let wd = omega * (1 - zeta * zeta).squareRoot()
        return 1 - exp(-zeta * omega * t) * (cos(wd * t) + zeta * omega / wd * sin(wd * t))
    }

    public static func focusKeyframes(peak: Double = focusPeak, samples: Int = 10) -> (values: [Double], times: [Double]) {
        var values: [Double] = []
        var times: [Double] = []
        for index in 0 ... samples {
            let t = focusDuration * Double(index) / Double(samples)
            values.append(peak * focusSpring(t))
            times.append(Double(index) / Double(samples) / 2)
        }
        for index in stride(from: samples - 1, through: 0, by: -1) {
            let t = focusDuration * Double(index) / Double(samples)
            values.append(peak * focusSpring(t))
            times.append(1 - Double(index) / Double(samples) / 2)
        }
        return (values, times)
    }

    private static let standardKeyframes = focusKeyframes()

    public static func focusOpacity(at elapsed: Double, duration: Double = 1.0, colorAlpha: Double = 1) -> Double {
        guard duration > 0, elapsed >= 0, elapsed <= duration else { return 0 }
        let x = elapsed / duration
        let frames = standardKeyframes
        var i = 0
        while i + 1 < frames.times.count && frames.times[i + 1] < x {
            i += 1
        }
        guard i + 1 < frames.times.count else { return frames.values[frames.values.count - 1] * colorAlpha }
        let t0 = frames.times[i]
        let t1 = frames.times[i + 1]
        let fraction = t1 > t0 ? (x - t0) / (t1 - t0) : 0
        return (frames.values[i] + (frames.values[i + 1] - frames.values[i]) * fraction) * colorAlpha
    }

    public static func supersessionFade(from value: Double, elapsed: Double, duration: Double = supersessionDuration) -> Double {
        guard elapsed > 0 else { return value }
        guard elapsed < duration else { return 0 }
        return value * (1 - elapsed / duration)
    }

    private static func basic(elapsed: Double, duration: Double, _ shape: (Double) -> Double) -> Double {
        guard duration > 0 else { return 1 }
        let x = min(max(elapsed / duration, 0), 1)
        return shape(x)
    }
}
