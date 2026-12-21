import Foundation
import ChatHistoryPosition

enum RowResidualKind: Hashable { case top, height }
enum ContentResidualKind: Hashable { case navigation, pinFollow, compensation }

struct SimResidual<Kind: Hashable>: Hashable {
    var amount: Double
    var begin: Double
    var curve: MotionCurve
    var kind: Kind

    func remaining(at t: Double) -> Double { amount * (1 - PositionCurves.progress(curve, elapsed: t - begin)) }
    func isFinished(at t: Double) -> Bool { t - begin >= curve.duration }
}

struct RowResidualAmounts: Hashable {
    var top: Double
    var height: Double
}

struct SimRowMotion: Hashable {
    static let negligible = 0.001
    private(set) var parts: [SimResidual<RowResidualKind>] = []

    var isEmpty: Bool { parts.isEmpty }

    func amounts(at t: Double) -> RowResidualAmounts {
        var top = 0.0, height = 0.0
        for part in parts {
            if part.kind == .top { top += part.remaining(at: t) } else { height += part.remaining(at: t) }
        }
        return RowResidualAmounts(top: top, height: height)
    }

    mutating func restart(adding top: Double, height: Double, at t: Double, curve: MotionCurve) {
        let left = amounts(at: t)
        parts.removeAll()
        let nextTop = top + left.top, nextHeight = height + left.height
        if abs(nextTop) > Self.negligible { parts.append(.init(amount: nextTop, begin: t, curve: curve, kind: .top)) }
        if abs(nextHeight) > Self.negligible { parts.append(.init(amount: nextHeight, begin: t, curve: curve, kind: .height)) }
    }

    mutating func prune(at t: Double) { parts.removeAll { $0.isFinished(at: t) } }

    func followingEdge(bottom: Bool) -> SimRowMotion {
        var copy = SimRowMotion()
        copy.parts = parts.compactMap { part in
            part.kind == .top ? part : (bottom ? .init(amount: part.amount, begin: part.begin, curve: part.curve, kind: .top) : nil)
        }
        return copy
    }
}

struct SimContentMotion: Hashable {
    private(set) var residuals: [SimResidual<ContentResidualKind>] = []

    var isEmpty: Bool { residuals.isEmpty }
    var hasNavigation: Bool { residuals.contains { $0.kind == .navigation } }

    func amount(at t: Double) -> Double { residuals.reduce(0) { $0 + $1.remaining(at: t) } }

    mutating func add(_ residual: SimResidual<ContentResidualKind>) {
        if abs(residual.amount) > SimRowMotion.negligible { residuals.append(residual) }
    }

    mutating func restart(adding amount: Double, at t: Double, curve: MotionCurve) {
        var folded = amount
        for r in residuals where r.kind != .navigation { folded += r.remaining(at: t) }
        residuals.removeAll { $0.kind != .navigation }
        add(.init(amount: folded, begin: t, curve: curve, kind: .pinFollow))
    }

    mutating func removeAll() { residuals.removeAll(keepingCapacity: true) }
    mutating func prune(at t: Double) { residuals.removeAll { $0.isFinished(at: t) } }
}
