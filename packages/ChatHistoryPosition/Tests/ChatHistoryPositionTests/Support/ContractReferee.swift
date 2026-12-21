import Foundation
import ChatHistoryPosition

struct ReferenceDecision: Hashable {
    var allowedDiscontinuity: Discontinuity?
    var exemptsAnchor = false
}

final class ContractReferee {
    weak var sim: PositionSim?
    private var highWater: UInt64 = 0
    private var unanimated: Set<UInt64> = []
    private var policy: MotionPolicy

    init(policy: MotionPolicy = .standard) { self.policy = policy }

    private var movingExempt: Bool { sim.map { $0.isNavigating || $0.isInputActive } ?? false }

    func apply(_ transaction: PositionTransaction, snapshot: Snapshot) -> ReferenceDecision {
        guard let sim else { return ReferenceDecision() }
        var discontinuity: Discontinuity? = !sim.isVisible ? .hidden : (sim.rowCount == 0 ? .instant : nil)
        var exempt = movingExempt, placing = false
        func allow(_ value: Discontinuity) { if discontinuity == nil { discontinuity = value } }
        for intent in transaction.intents.sorted(by: { $0.id < $1.id }) where intent.id.raw > highWater {
            highWater = intent.id.raw; exempt = true
            switch intent.kind {
            case .open: allow(.instant)
            case .jump(let jump): placing = true; if !jump.animated { allow(.instant); unanimated.insert(intent.id.raw) }
            case .toNewest(let request): placing = true; if !request.animated { allow(.instant) }
            case .toOldest(let animated), .reveal(_, let animated): placing = true; if !animated { allow(.instant) }
            case .goDown, .promptHold, .ownSend, .reselect: placing = true
            case .keepInPlace: break
            }
        }
        if !transaction.resolutions.isEmpty {
            exempt = true; placing = true
            for resolution in transaction.resolutions {
                switch resolution {
                case .found(let id, _, _), .quoteMissing(let id, _), .missing(let id):
                    if unanimated.contains(id.raw) { allow(.instant) }
                }
            }
        }
        if transaction.cause == .width || transaction.cause == .theme || transaction.animation == .instant { allow(.instant) }
        if let lines = transaction.lines {
            let old = sim.lines
            if lines.scale != old.scale || lines.viewportPx != old.viewportPx { allow(.instant); exempt = true }
            else if sim.mode.kind == .held, lines.topPx > old.topPx || lines.bottomPx - lines.viewportPx < old.bottomPx - old.viewportPx { exempt = true }
        }
        if policy == .reduced && (placing || transaction.animation != .instant) { allow(.instant) }
        if let held = sim.mode.anchor?.key, transaction.ops.contains(where: {
            switch $0 {
            case .delete(let keys): return keys.contains(held)
            case .replaceWindow(let rows): return !rows.contains { $0.key == held }
            default: return false
            }
        }) { exempt = true }
        return ReferenceDecision(allowedDiscontinuity: discontinuity, exemptsAnchor: exempt)
    }

    func handle(_ event: PositionEvent, snapshot: Snapshot) -> ReferenceDecision {
        var exempt = movingExempt
        var discontinuity: Discontinuity? = (sim?.isVisible == false) ? .hidden : nil
        switch event {
        case .visibility: discontinuity = .hidden
        case .motionPolicy(let value): policy = value
        case .inputBegan, .inputStep, .inputEnded, .frame, .navigationMotionEnded: exempt = true
        case .timer(let request): if case .inputIdle = request.kind { exempt = true }
        case .pageFailed: break
        }
        return ReferenceDecision(allowedDiscontinuity: discontinuity, exemptsAnchor: exempt)
    }

    func refine(_ reference: ReferenceDecision, decision: Decision, before: FrameSample, anchor: (key: RowKey, pointPx: Px)?,
                sim: PositionSim) -> ReferenceDecision {
        var refined = reference
        let scale = Double(sim.lines.scale.factor)
        if case .start(let start) = decision.navigation {
            let far = abs(before.presentedOffsetPt * scale - Double(sim.clampToRange(start.targetOffsetPx))) > Double(sim.lines.viewportPx)
            if far || sim.lastFarStart || start.style == .carousel { refined.allowedDiscontinuity = refined.allowedDiscontinuity ?? .teleport }
        }
        if let anchor, let modelY = before.anchor?.modelYPt, let top = sim.geometry.topPx(of: anchor.key) {
            let kept = Double(top + anchor.pointPx) - modelY * scale, range = sim.scrollRange, tol = Double(sim.lines.epsilonPx) + 1e-6
            if kept > Double(range.upperBound) + tol || kept < Double(range.lowerBound) - tol { refined.exemptsAnchor = true }
        }
        return refined
    }
}
