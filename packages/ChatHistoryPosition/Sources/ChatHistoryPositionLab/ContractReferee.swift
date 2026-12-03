import Foundation
import ChatHistoryPosition

public final class ContractReferee: PositionReferee {
    public weak var sim: PositionSim?
    private var highWater: UInt64 = 0
    private var unanimated: Set<UInt64> = []
    private var policy = MotionPolicy.standard

    public init(policy: MotionPolicy = .standard) {
        self.policy = policy
    }

    private func reference(_ discontinuity: Discontinuity?, _ exemptions: Set<RecordFlag>) -> ReferenceDecision {
        ReferenceDecision(offsetPx: 0, documentPx: 0, keys: [], mode: sim?.mode ?? .empty, governing: "contract", allowedDiscontinuity: discontinuity,
                          exemptions: exemptions)
    }

    private func movingExemptions() -> Set<RecordFlag> {
        guard let sim = sim else { return [] }
        var exemptions: Set<RecordFlag> = []
        if sim.isNavigating { exemptions.insert(.navigating) }
        if sim.isInputActive { exemptions.insert(.tracking) }
        return exemptions
    }

    public func apply(_ transaction: PositionTransaction, snapshot: Snapshot) -> ReferenceDecision {
        guard let sim = sim else { return reference(nil, []) }
        var discontinuity: Discontinuity?
        var exemptions = movingExemptions()
        func allow(_ value: Discontinuity) {
            if discontinuity == nil { discontinuity = value }
        }
        if !sim.isVisible { allow(.hidden) }
        if transaction.reset != nil && transaction.reset != .relocationKeepingRows { allow(.openingFrameZero) }
        if sim.rowCount == 0 { allow(.openingFrameZero) }
        var placing = false
        for intent in transaction.intents.sorted(by: { $0.id < $1.id }) where intent.id.raw > highWater {
            highWater = intent.id.raw
            exemptions.insert(.intentPlacement)
            switch intent.kind {
            case .open:
                allow(.openingFrameZero)
            case .jump(let jump):
                placing = true
                if !jump.animated {
                    allow(.instantPlacement)
                    unanimated.insert(intent.id.raw)
                }
            case .toNewest(let request):
                placing = true
                if !request.animated { allow(.instantPlacement) }
            case .toOldest(let animated), .reveal(_, let animated):
                placing = true
                if !animated { allow(.instantPlacement) }
            case .goDown, .promptHold, .ownSend, .reselect:
                placing = true
            case .keepInPlace:
                break
            }
        }
        if !transaction.resolutions.isEmpty {
            exemptions.insert(.intentPlacement)
            placing = true
            for resolution in transaction.resolutions {
                let id: IntentId
                switch resolution {
                case .found(let found, _, _), .quoteMissing(let found, _), .missing(let found): id = found
                }
                if unanimated.contains(id.raw) { allow(.instantPlacement) }
            }
        }
        if transaction.cause == .width || transaction.cause == .theme { allow(.reflow) }
        if transaction.animation == .instant { allow(transaction.cause == .opening ? .openingFrameZero : .reflow) }
        if let lines = transaction.lines {
            let old = sim.lines
            if lines.scale != old.scale {
                allow(.scale)
                exemptions.insert(.viewportResized)
            } else {
                if lines.viewportPx != old.viewportPx {
                    allow(.viewportHeight)
                    exemptions.insert(.viewportResized)
                }
                if sim.mode.kind == .held {
                    if lines.topPx > old.topPx { exemptions.insert(.holdCoveredByHeader) }
                    if lines.bottomPx - lines.viewportPx < old.bottomPx - old.viewportPx { exemptions.insert(.holdCoveredByComposer) }
                }
            }
        }
        if policy == .reduced && (placing || transaction.animation != .instant) { allow(.reducedMotion) }
        if let held = sim.mode.anchor?.key, removes(held, in: transaction.ops) {
            exemptions.insert(.handover)
        }
        return reference(discontinuity, exemptions)
    }

    private func removes(_ key: RowKey, in ops: [RowOp]) -> Bool {
        guard let sim = sim else { return false }
        for op in ops {
            switch op {
            case .delete(let keys):
                if keys.contains(key) { return true }
            case .deleteRun(let first, let count):
                guard let keys = Optional(sim.keys), let start = keys.firstIndex(of: first) else { continue }
                if keys[start..<min(keys.count, start + count)].contains(key) { return true }
            case .replaceWindow(let rows):
                if !rows.contains(where: { $0.key == key }) { return true }
            default:
                continue
            }
        }
        return false
    }

    public func handle(_ event: PositionEvent, snapshot: Snapshot) -> ReferenceDecision {
        var exemptions = movingExemptions()
        var discontinuity: Discontinuity?
        switch event {
        case .visibility:
            discontinuity = .hidden
        case .motionPolicy(let value):
            policy = value
        case .inputBegan, .inputStep, .inputEnded, .frame:
            exemptions.insert(.tracking)
        case .timer(let request):
            if case .inputIdle = request.kind { exemptions.insert(.tracking) }
        case .navigationMotionEnded:
            exemptions.insert(.navigating)
        case .lock, .unlock, .pageFailed:
            break
        }
        if let sim = sim, !sim.isVisible { discontinuity = .hidden }
        return reference(discontinuity, exemptions)
    }

    public func refine(_ reference: ReferenceDecision, decision: Decision, before: FrameSample, anchor: (key: RowKey, pointPx: Px)?,
                       sim: PositionSim) -> ReferenceDecision {
        var refined = reference
        if case .start(let start) = decision.navigation {
            let scale = Double(sim.lines.scale.factor)
            let presented = before.presentedOffsetPt * scale
            let far = abs(presented - Double(sim.clampToRange(start.targetOffsetPx))) > Double(sim.lines.viewportPx)
            if far || sim.lastApplication.farStart || sim.lastApplication.teleported || start.style == .carousel {
                refined.allowedDiscontinuity = refined.allowedDiscontinuity ?? (start.style == .carousel ? .carouselStart : .teleportStart)
            }
        }
        if let anchor = anchor, let modelY = before.anchor?.modelYPt, let top = sim.modelTopPx(of: anchor.key) {
            let scale = Double(sim.lines.scale.factor)
            let kept = Double(top + anchor.pointPx) - modelY * scale
            let range = sim.scrollRange
            let tolerance = Double(sim.lines.epsilonPx) + 1e-6
            if kept > Double(range.upperBound) + tolerance || kept < Double(range.lowerBound) - tolerance {
                refined.exemptions.insert(.edgeClamped)
            }
        }
        return refined
    }
}
