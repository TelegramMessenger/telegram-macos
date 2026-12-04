import Foundation
import ChatHistoryPosition

public final class HistoryPositionOracle {
    public let configuration: OracleConfiguration
    public private(set) var checksByInvariant: [InvariantId: Int] = [:]
    public private(set) var violations: [Violation] = []
    public private(set) var events: [EventRecord] = []
    public private(set) var aliases: [Int64: Int64] = [:]

    private struct Pending {
        var record: TransactionRecord
        var decision: DecisionRecord
        var reference: ReferenceDecision?
    }

    private struct Window {
        var record: TransactionRecord
        var reference: ReferenceDecision?
        var before: FrameSample?
        var instant: FrameSample
        var end: Double
        var anchorStill: Bool
        var anchorRowStill: Bool
    }

    private var previous: FrameSample?
    private var lastFrame: FrameSample?
    private var pending: [Pending] = []
    private var window: Window?
    private var origin: ResidualOrigin?
    private var expected: ExpectedGeometry?

    public init(configuration: OracleConfiguration = OracleConfiguration()) {
        self.configuration = configuration
    }

    public func observe(_ record: TransactionRecord, decision: DecisionRecord, reference: ReferenceDecision?) {
        pending.append(Pending(record: record, decision: decision, reference: reference))
        expected = decision.expected
        for key in record.inserted {
            aliases[key] = nil
        }
        for rename in record.renamed {
            aliases[rename.to] = nil
        }
        for rename in record.renamed {
            aliases[rename.from] = rename.to
        }
    }

    public var checks: Int {
        checksByInvariant.values.reduce(0, +)
    }

    public func observe(event: EventRecord) {
        events.append(event)
    }

    public func observe(_ sample: FrameSample) {
        let tolerance = configuration.tolerancePt
        defer {
            previous = sample
            if sample.phase == .frame { lastFrame = sample }
        }
        if let update = combinedPending() {
            pending.removeAll()
            if let before = previous {
                record(.instant, Invariants.instant(before: before, after: sample, record: update.record, reference: update.reference, tolerance: tolerance))
                record(.anchor, Invariants.anchorAtInstant(before: before, after: sample, reference: update.reference, tolerance: tolerance,
                                                           presentedMayStep: update.reference?.allowedDiscontinuity != nil))
                record(.side, Invariants.sideAtInstant(before: before, after: sample, record: update.record, reference: update.reference, tolerance: tolerance))
                record(.presence, Invariants.presence(before: before, after: sample, record: update.record, reference: update.reference,
                                                      origin: origin, configuration: configuration))
            }
            if update.record.animated { origin = ResidualOrigin(instant: sample, duration: update.record.motionDuration) }
            record(.pin, Invariants.pin(previous: nil, current: sample, tolerance: tolerance))
            let end = sample.time + update.record.motionDuration + configuration.frame + 1e-9
            let discontinuous = update.reference?.allowedDiscontinuity != nil
            let stillnessSample = discontinuous ? sample : previous
            let still = stillnessSample.map { Invariants.anchorPointIsStill($0, since: discontinuous ? nil : lastFrame, tolerance: tolerance) } ?? false
            let rowStill = stillnessSample.map { Invariants.anchorIsStill($0, tolerance: tolerance) } ?? false
            window = Window(record: update.record, reference: update.reference, before: previous, instant: sample, end: end, anchorStill: still,
                            anchorRowStill: rowStill)
        } else {
            if let before = previous {
                record(.presence, Invariants.presence(before: before, after: sample, record: nil, reference: nil, origin: origin, configuration: configuration))
                record(.pin, Invariants.pin(previous: before, current: sample, tolerance: tolerance))
            } else {
                record(.pin, Invariants.pin(previous: nil, current: sample, tolerance: tolerance))
            }
            continueWindow(with: sample)
        }
        record(.rest, Invariants.rest(sample: sample, expected: expected, tolerance: tolerance))
        record(.presence, Invariants.doubleDraw(sample, aliases: aliases))
    }

    private func continueWindow(with sample: FrameSample) {
        guard let current = window else { return }
        let interrupted = sample.input != nil || (sample.navigation != nil && current.instant.navigation == nil)
        guard !interrupted, sample.time <= current.end else {
            window = nil
            return
        }
        let tolerance = configuration.tolerancePt
        if current.reference?.exemptsAnchor != true && current.anchorStill {
            record(.anchor, Invariants.anchorHolds(instant: current.instant, sample: sample, tolerance: tolerance))
        }
        if let before = current.before {
            record(.side, Invariants.sideHolds(before: before, after: current.instant, sample: sample, record: current.record, reference: current.reference,
                                        anchorStill: current.anchorRowStill, tolerance: tolerance))
        }
    }

    private func combinedPending() -> Pending? {
        guard var combined = pending.first else { return nil }
        for next in pending.dropFirst() {
            combined.record.changes += next.record.changes
            combined.record.deleted += next.record.deleted
            combined.record.inserted += next.record.inserted
            combined.record.renamed += next.record.renamed
            combined.record.flags.formUnion(next.record.flags)
            combined.record.animated = combined.record.animated || next.record.animated
            combined.record.motionDuration = max(combined.record.motionDuration, next.record.motionDuration)
            combined.decision = next.decision
            switch (combined.reference, next.reference) {
            case (var a?, let b?):
                a.exemptions.formUnion(b.exemptions)
                a.allowedDiscontinuity = a.allowedDiscontinuity ?? b.allowedDiscontinuity
                a.anchor = b.anchor ?? a.anchor
                a.offsetPx = b.offsetPx
                a.documentPx = b.documentPx
                a.keys = b.keys
                a.mode = b.mode
                combined.reference = a
            default:
                combined.reference = nil
            }
        }
        return combined
    }

    private func record(_ invariant: InvariantId, _ found: [Violation]?) {
        guard let found = found else { return }
        checksByInvariant[invariant, default: 0] += 1
        violations.append(contentsOf: found)
    }

    public func finish() -> [Violation] {
        window = nil
        return violations
    }
}
