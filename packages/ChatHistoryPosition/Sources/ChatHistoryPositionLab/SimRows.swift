import Foundation
import ChatHistoryPosition

struct SimInner: Hashable {
    var headerPx: Px
    var appendixPx: Px

    func contentPx(height: Px) -> Px {
        max(0, height - headerPx - appendixPx)
    }

    static func make(_ layout: InnerLayout?, heightPx: Px, scale: PixelScale) -> SimInner {
        let header = min(scale.px(layout?.headerPt ?? InnerLayout.standard.headerPt), heightPx)
        let appendix = min(scale.px(layout?.appendixPt ?? 0), heightPx - header)
        return SimInner(headerPx: max(0, header), appendixPx: max(0, appendix))
    }

    func changed(from oldHeight: Px, to newHeight: Px, at location: ChangeLocation) -> SimInner {
        let delta = newHeight - oldHeight
        var header = headerPx
        var appendix = appendixPx
        var content = contentPx(height: oldHeight)
        switch location {
        case .start:
            header += delta
        case .end:
            appendix += delta
        case .whole:
            content += delta
        case .at(let y):
            if y < headerPx {
                header += delta
            } else if y < headerPx + content {
                content += delta
            } else {
                appendix += delta
            }
        case .reflow:
            guard oldHeight > 0 else { return SimInner(headerPx: 0, appendixPx: 0) }
            header = (headerPx * newHeight + oldHeight / 2) / oldHeight
            appendix = (appendixPx * newHeight + oldHeight / 2) / oldHeight
            content = newHeight - header - appendix
        }
        var parts = [header, content, appendix]
        var excess: Px = 0
        for i in parts.indices where parts[i] < 0 {
            excess += parts[i]
            parts[i] = 0
        }
        for i in [1, 0, 2] where excess < 0 {
            let take = min(parts[i], -excess)
            parts[i] -= take
            excess += take
        }
        let total = parts[0] + parts[1] + parts[2]
        if total != newHeight {
            parts[1] += newHeight - total
        }
        return SimInner(headerPx: max(0, parts[0]), appendixPx: max(0, min(parts[2], newHeight - max(0, parts[0]))))
    }
}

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
        case .end, .whole:
            return p >= Double(newHeightPx) - 1
        case .start:
            return p <= 1
        case .at(let y):
            return abs(p - Double(y)) <= 1
        case .reflow:
            return false
        }
    }

    func oldPoint(_ p: Double) -> Double {
        let oldHeight = Double(oldHeightPx)
        let delta = Double(newHeightPx - oldHeightPx)
        switch location {
        case .end, .whole:
            return min(p, oldHeight)
        case .start:
            return p - delta
        case .at(let at):
            let y = Double(at)
            if p < y { return p }
            if delta >= 0 { return p < y + delta ? y : p - delta }
            return p - delta
        case .reflow:
            return newHeightPx > 0 ? p * oldHeight / Double(newHeightPx) : 0
        }
    }
}

struct MorphStage: Hashable {
    var inverse: LocationInverse
    var begin: Double
    var curve: MotionCurve
    var carried: Double
    var contentTopFrom: Double
    var contentBottomFrom: Double

    func remaining(at t: Double) -> Double {
        1 - PositionCurves.progress(curve, elapsed: t - begin)
    }

    func isFinished(at t: Double) -> Bool {
        t - begin >= curve.duration
    }
}

struct InnerMorph: Hashable {
    private(set) var stages: [MorphStage] = []

    var isEmpty: Bool { stages.isEmpty }

    mutating func add(_ inverse: LocationInverse, at t: Double, curve: MotionCurve, contentFrom: (top: Double, bottom: Double)) {
        if var last = stages.last {
            last.carried = last.remaining(at: t)
            stages[stages.count - 1] = last
            if let cut = stages.lastIndex(where: { $0.carried == 0 }) {
                stages.removeFirst(cut + 1)
            }
        }
        stages.append(MorphStage(inverse: inverse, begin: t, curve: curve, carried: 1, contentTopFrom: contentFrom.top, contentBottomFrom: contentFrom.bottom))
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

    func presentedContent(top: Double, bottom: Double, at t: Double) -> (top: Double, bottom: Double) {
        guard let newest = stages.last else { return (top, bottom) }
        let left = newest.remaining(at: t)
        return (top + (newest.contentTopFrom - top) * left, bottom + (newest.contentBottomFrom - bottom) * left)
    }

    func isFinished(at t: Double) -> Bool {
        stages.last.map { $0.isFinished(at: t) } ?? true
    }
}
