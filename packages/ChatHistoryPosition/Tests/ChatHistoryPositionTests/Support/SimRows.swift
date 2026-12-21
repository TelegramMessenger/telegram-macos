import Foundation
import ChatHistoryPosition

struct LocationInverse: Hashable {
    var location: ChangeLocation
    var oldHeightPx: Px
    var newHeightPx: Px

    static func identity(heightPx: Px) -> LocationInverse {
        LocationInverse(location: .at(0), oldHeightPx: heightPx, newHeightPx: heightPx)
    }

    func collapses(_ p: Double) -> Bool {
        guard newHeightPx < oldHeightPx else { return false }
        if location != .reflow && p >= Double(newHeightPx) - 1 { return true }
        switch location {
        case .end, .whole: return p >= Double(newHeightPx) - 1
        case .start: return p <= 1
        case .at(let y): return abs(p - Double(y)) <= 1
        case .reflow: return false
        }
    }

    func oldPoint(_ p: Double) -> Double {
        let oldHeight = Double(oldHeightPx)
        let delta = Double(newHeightPx - oldHeightPx)
        switch location {
        case .end, .whole: return min(p, oldHeight)
        case .start: return p - delta
        case .at(let at):
            let y = Double(at)
            if p < y { return p }
            return delta >= 0 && p < y + delta ? y : p - delta
        case .reflow: return newHeightPx > 0 ? p * oldHeight / Double(newHeightPx) : 0
        }
    }
}

struct MorphStage: Hashable {
    var inverse: LocationInverse
    var begin: Double
    var curve: MotionCurve
    var carried: Double

    func remaining(at t: Double) -> Double { 1 - PositionCurves.progress(curve, elapsed: t - begin) }
    func isFinished(at t: Double) -> Bool { t - begin >= curve.duration }
}

struct InnerMorph: Hashable {
    private(set) var stages: [MorphStage] = []

    mutating func add(_ inverse: LocationInverse, at t: Double, curve: MotionCurve) {
        if var last = stages.last {
            last.carried = last.remaining(at: t)
            stages[stages.count - 1] = last
            if let cut = stages.lastIndex(where: { $0.carried == 0 }) { stages.removeFirst(cut + 1) }
        }
        stages.append(MorphStage(inverse: inverse, begin: t, curve: curve, carried: 1))
    }

    func presentedPoint(_ p: Double, at t: Double) -> Double {
        guard let newest = stages.last else { return p }
        var coordinates = [Double](repeating: 0, count: stages.count + 1)
        coordinates[stages.count] = p
        for k in stride(from: stages.count - 1, through: 0, by: -1) {
            coordinates[k] = stages[k].inverse.oldPoint(coordinates[k + 1])
        }
        var presented = coordinates[0]
        for k in 1..<stages.count {
            presented = coordinates[k] + (presented - coordinates[k]) * stages[k - 1].carried
        }
        return p + (presented - p) * newest.remaining(at: t)
    }

    func isFinished(at t: Double) -> Bool { stages.last.map { $0.isFinished(at: t) } ?? true }
}
