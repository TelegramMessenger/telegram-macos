import Foundation
import ChatHistoryPosition

struct RowResidualPart: Hashable {
    enum Kind: Hashable {
        case top
        case height
    }

    var kind: Kind
    var amount: Double
    var begin: Double
    var curve: MotionCurve

    func remaining(at t: Double) -> Double {
        amount * (1 - PositionCurves.progress(curve, elapsed: t - begin))
    }

    func isFinished(at t: Double) -> Bool {
        t - begin >= curve.duration
    }
}

struct RowResidualAmounts: Hashable {
    var top: Double
    var height: Double

    var isZero: Bool { top == 0 && height == 0 }
}

struct SimRowMotion: Hashable {
    static let negligible = 0.001

    private(set) var parts: [RowResidualPart] = []

    var isEmpty: Bool { parts.isEmpty }

    func amounts(at t: Double) -> RowResidualAmounts {
        var result = RowResidualAmounts(top: 0, height: 0)
        for part in parts {
            switch part.kind {
            case .top: result.top += part.remaining(at: t)
            case .height: result.height += part.remaining(at: t)
            }
        }
        return result
    }

    mutating func add(top: Double, height: Double, at t: Double, curve: MotionCurve, foldLimit: Int) {
        guard abs(top) > SimRowMotion.negligible || abs(height) > SimRowMotion.negligible else { return }
        var top = top
        var height = height
        if parts.count >= foldLimit {
            let left = amounts(at: t)
            top += left.top
            height += left.height
            parts.removeAll()
        }
        append(top: top, height: height, at: t, curve: curve)
    }

    mutating func restart(adding top: Double, height: Double, at t: Double, curve: MotionCurve) {
        let left = amounts(at: t)
        parts.removeAll()
        append(top: top + left.top, height: height + left.height, at: t, curve: curve)
    }

    mutating func prune(at t: Double) {
        parts.removeAll { $0.isFinished(at: t) }
    }

    func followingEdge(bottom: Bool) -> SimRowMotion {
        var copy = SimRowMotion()
        copy.parts = parts.compactMap { part in
            switch part.kind {
            case .top: return part
            case .height: return bottom ? RowResidualPart(kind: .top, amount: part.amount, begin: part.begin, curve: part.curve) : nil
            }
        }
        return copy
    }

    private mutating func append(top: Double, height: Double, at t: Double, curve: MotionCurve) {
        if abs(top) > SimRowMotion.negligible {
            parts.append(RowResidualPart(kind: .top, amount: top, begin: t, curve: curve))
        }
        if abs(height) > SimRowMotion.negligible {
            parts.append(RowResidualPart(kind: .height, amount: height, begin: t, curve: curve))
        }
    }
}

struct SimResidual: Hashable {
    enum Kind: Hashable {
        case navigation
        case pinFollow
        case compensation
        case carousel
        case keyStep
    }

    var amount: Double
    var begin: Double
    var curve: MotionCurve
    var kind: Kind

    func remaining(at t: Double) -> Double {
        amount * (1 - PositionCurves.progress(curve, elapsed: t - begin))
    }

    func isFinished(at t: Double) -> Bool {
        t - begin >= curve.duration
    }

    var foldsOnUpdate: Bool {
        kind == .pinFollow || kind == .compensation
    }
}

struct SimContentMotion: Hashable {
    private(set) var residuals: [SimResidual] = []

    var isEmpty: Bool { residuals.isEmpty }

    func amount(at t: Double) -> Double {
        residuals.reduce(0) { $0 + $1.remaining(at: t) }
    }

    mutating func add(_ residual: SimResidual) {
        guard abs(residual.amount) > SimRowMotion.negligible else { return }
        residuals.append(residual)
    }

    mutating func addPinFollow(_ follow: Double, at t: Double, curve: MotionCurve, foldLimit: Int) {
        var folded = follow
        let own = residuals.filter { $0.kind == .pinFollow }
        if own.count >= foldLimit && own.count == residuals.count {
            folded += amount(at: t)
            residuals.removeAll()
        }
        add(SimResidual(amount: folded, begin: t, curve: curve, kind: .pinFollow))
    }

    mutating func restart(adding amount: Double, at t: Double, curve: MotionCurve) {
        var folded = amount
        for residual in residuals where residual.foldsOnUpdate {
            folded += residual.remaining(at: t)
        }
        residuals.removeAll { $0.foldsOnUpdate }
        add(SimResidual(amount: folded, begin: t, curve: curve, kind: .pinFollow))
    }

    mutating func removeAll(keeping kinds: Set<SimResidual.Kind> = []) {
        residuals.removeAll { !kinds.contains($0.kind) }
    }

    mutating func prune(at t: Double) {
        residuals.removeAll { $0.isFinished(at: t) }
    }

    var hasNavigation: Bool {
        residuals.contains { $0.kind == .navigation }
    }
}
