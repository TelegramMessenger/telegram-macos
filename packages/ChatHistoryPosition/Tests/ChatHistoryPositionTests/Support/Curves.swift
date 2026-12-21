import Foundation
import ChatHistoryPosition

enum PositionCurves {
    static let easeOutControlPoints = (x1: 0.0, y1: 0.0, x2: Double(Float(0.58)), y2: 1.0)
    static let navigationControlPoints = (x1: 0.5, y1: Double(Float(1.0) + Float(0.4) / Float(3.0)), x2: 1.0, y2: 1.0)
    static let easeOutMaxSlope = easeOutControlPoints.y2 / easeOutControlPoints.x2
    static let navigationMaxSlope = navigationControlPoints.y1 / navigationControlPoints.x1
    static let lineScrollPoints = 24.0

    static func progress(_ curve: MotionCurve, elapsed: Double) -> Double {
        switch curve {
        case .easeOut(let duration):
            guard duration > 0 else { return 1 }
            let p = easeOutControlPoints
            return min(max(bezier(min(max(elapsed / duration, 0), 1), p.x1, p.y1, p.x2, p.y2), 0), 1)
        case .bezier(let x1, let y1, let x2, let y2, let duration):
            guard duration > 0 else { return 1 }
            return min(max(bezier(min(max(elapsed / duration, 0), 1), x1, y1, x2, y2), 0), 1)
        case .spring(_, _, _, let duration, let delay):
            guard duration > 0 else { return 1 }
            return min(1, max(0, elapsed - delay) / duration)
        }
    }

    static func bezier(_ x: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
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
}
