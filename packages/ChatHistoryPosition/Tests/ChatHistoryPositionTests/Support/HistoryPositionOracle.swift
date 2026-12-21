import Foundation
import ChatHistoryPosition

final class HistoryPositionOracle {
    private(set) var checksByInvariant: [InvariantId: Int] = [:]
    private(set) var violations: [Violation] = []
    private(set) var aliases: [Int64: Int64] = [:]

    private var previous: FrameSample?, lastFrame: FrameSample?, origin: ResidualOrigin?
    private var pending: [(record: TransactionRecord, reference: ReferenceDecision?)] = []
    private var window: (record: TransactionRecord, reference: ReferenceDecision?, before: FrameSample?, instant: FrameSample, end: Double, anchorStill: Bool, anchorRowStill: Bool)?

    func observe(_ record: TransactionRecord, reference: ReferenceDecision?) {
        pending.append((record, reference))
        for key in record.inserted { aliases[key] = nil }
        for rename in record.renamed { aliases[rename.to] = nil }
        for rename in record.renamed { aliases[rename.from] = rename.to }
    }

    func observe(_ sample: FrameSample) {
        defer { previous = sample; if sample.phase == .frame { lastFrame = sample } }
        if let update = combinedPending() {
            pending.removeAll()
            if let before = previous {
                record(.instant, Invariants.instant(before: before, after: sample, record: update.record, reference: update.reference))
                record(.anchor, Invariants.anchorAtInstant(before: before, after: sample, reference: update.reference, presentedMayStep: update.reference?.allowedDiscontinuity != nil))
                record(.side, Invariants.sideAtInstant(before: before, after: sample, record: update.record, reference: update.reference))
                record(.presence, Invariants.presence(before: before, after: sample, record: update.record, reference: update.reference, origin: origin))
            }
            if update.record.animated { origin = ResidualOrigin(instant: sample, duration: update.record.motionDuration) }
            record(.pin, Invariants.pin(previous: nil, current: sample))
            let discontinuous = update.reference?.allowedDiscontinuity != nil
            let stillness = discontinuous ? sample : previous
            window = (update.record, update.reference, previous, sample, sample.time + update.record.motionDuration + Invariants.frame + 1e-9,
                      stillness.map { Invariants.anchorPointIsStill($0, since: discontinuous ? nil : lastFrame) } ?? false,
                      stillness.map(Invariants.anchorIsStill) ?? false)
        } else {
            if let before = previous { record(.presence, Invariants.presence(before: before, after: sample, record: nil, reference: nil, origin: origin)) }
            record(.pin, Invariants.pin(previous: previous, current: sample))
            if let current = window {
                if sample.hasInput || (sample.isNavigating && !current.instant.isNavigating) || sample.time > current.end {
                    window = nil
                } else {
                    if current.reference?.exemptsAnchor != true && current.anchorStill {
                        record(.anchor, Invariants.anchorHolds(instant: current.instant, sample: sample))
                    }
                    if let before = current.before {
                        record(.side, Invariants.sideHolds(before: before, after: current.instant, sample: sample, record: current.record, reference: current.reference, anchorStill: current.anchorRowStill))
                    }
                }
            }
        }
        record(.rest, Invariants.rest(sample: sample))
        record(.presence, Invariants.doubleDraw(sample, aliases: aliases))
    }

    private func combinedPending() -> (record: TransactionRecord, reference: ReferenceDecision?)? {
        guard var combined = pending.first else { return nil }
        for next in pending.dropFirst() {
            combined.record.changes += next.record.changes
            combined.record.deleted += next.record.deleted
            combined.record.inserted += next.record.inserted
            combined.record.renamed += next.record.renamed
            combined.record.animated = combined.record.animated || next.record.animated
            combined.record.motionDuration = max(combined.record.motionDuration, next.record.motionDuration)
            if let a = combined.reference, let b = next.reference {
                combined.reference = ReferenceDecision(allowedDiscontinuity: a.allowedDiscontinuity ?? b.allowedDiscontinuity, exemptsAnchor: a.exemptsAnchor || b.exemptsAnchor)
            } else {
                combined.reference = nil
            }
        }
        return combined
    }

    private func record(_ invariant: InvariantId, _ found: [Violation]?) {
        guard let found else { return }
        checksByInvariant[invariant, default: 0] += 1
        violations.append(contentsOf: found)
    }

    func finish() -> [Violation] { window = nil; return violations }
}
