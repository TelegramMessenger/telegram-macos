import SwiftSignalKit

public enum AnalyticsRecordingEnqueueResult {
    case accepted
    case partiallyAccepted
    case rejected
}

public final class AnalyticsRecordingJourney: AnalyticsRuledJourney {
    public typealias Spec = AnalyticsFlows.ChatRecording

    let scope: AnalyticsScope?
    var flow: AnalyticsFlow<Spec>?
    var state: [UInt8] = []

    public init(context: AnalyticsContext, kind: Spec.RecordingKind, surface: Spec.Surface, initialMode: Spec.InitialMode, via: AnalyticsValues.Via? = nil, source: AnalyticsScreen? = nil) {
        self.scope = Self.eligibleScope(for: context, source: source)
        start(context: context, source: source, prepare: {
            $0.set(recordingKind: kind)
            $0.set(surface: surface)
            $0.set(initialMode: initialMode)
            $0.set(via: via)
            $0.step(.attempt)
        }, activate: { _ in
            apply(3, 0, [kind == .voice, initialMode == .locked])
        })
    }

    @discardableResult
    private func run(_ event: UInt8, _ flags: [Bool] = [], _ bytes: [UInt8] = [], text: String? = nil) -> UInt8? {
        scope?.perform { apply(3, event, flags, bytes, text: text) } ?? nil
    }

    fileprivate func restrict(to context: AnalyticsContext) { restrictScope(to: context) }

    public func permissionResolved(granted: Bool) { run(1, [granted]) }
    public func started() { run(2) }
    public func lock() { run(3) }
    public func paused() { run(4) }
    public func previewReady() { run(5) }

    public func trimChanged(changed: @autoclosure () -> Bool, committed: Bool) {
        scope?.perform {
            guard let pending = apply(3, 6) else { return }
            let changed = pending == 1 || changed()
            guard scope?.isValid == true else { return }
            apply(3, 7, [changed, committed])
        }
    }

    public func trimApplied() { run(8) }
    public func resumed() { run(9) }
    public func setOneTime(_ value: Bool) { run(10, [value]) }
    public func beginTranscription() { run(11) }
    public func draftInserted() { run(12) }
    public func step(_ step: Spec.Step) { run(13, text: step.rawValue) }
    public func blocked(_ reason: Spec.LastBlocker) { run(14, text: reason.rawValue) }
    public func fail(_ reason: Spec.LastBlocker) { run(15, text: reason.rawValue) }
    public func cancel() { run(16) }

    public func prepareSubmission(via: Spec.SubmitVia) -> AnalyticsRecordingRequest? {
        run(17, text: via.rawValue).map { _ in AnalyticsRecordingRequest(journey: self) }
    }

    fileprivate func commit(scheduled: Bool) -> AnalyticsRecordingSubmission? {
        run(18, [scheduled]).map { _ in AnalyticsRecordingSubmission(journey: self) }
    }

    fileprivate func preparationStep(_ step: Spec.Step) { run(19, text: step.rawValue) }
    fileprivate func cancelPreparation() { run(20) }
    fileprivate func failPreparation(_ reason: Spec.LastBlocker) { run(21, text: reason.rawValue) }
    fileprivate func endPreparation() { scope?.policy.sync { _ = apply(3, 22) } }

    fileprivate func resolve(_ buildResult: () -> AnalyticsRecordingEnqueueResult?) {
        scope?.perform {
            guard let stage = apply(3, 23) else { return }
            let result: UInt8 = switch buildResult() {
            case nil: 0
            case .accepted?: 1
            case .partiallyAccepted?: 2
            case .rejected?: 3
            }
            guard scope?.isValid == true else { return }
            apply(3, 24, [], [stage, result])
        }
    }

    public func discard() {
        endObservation()
    }

    func revokeAnalytics() {
        resetFlow()
        state = []
    }

    var retainedStateCount: Int { retained([], extra: state.isEmpty ? 0 : 2 + (state[1] >> 1).nonzeroBitCount) }

    deinit {
        discard()
    }
}

public final class AnalyticsRecordingSubmission: AnalyticsJourneyHandle<AnalyticsRecordingJourney> {
    public func complete(buildResult: () -> Bool?) {
        journey.resolve { buildResult().map { $0 ? .accepted : .rejected } }
    }

    public func completeEnqueue(buildResult: () -> AnalyticsRecordingEnqueueResult?) {
        journey.resolve(buildResult)
    }

    public func end() {
        journey.discard()
    }

    deinit {
        end()
    }
}


public final class AnalyticsRecordingRequest: AnalyticsJourneyHandle<AnalyticsRecordingJourney> {
    public func restrict(to context: AnalyticsContext) {
        journey.restrict(to: context)
    }

    public func observingPreparation<Value, Failure>(_ signal: Signal<Value, Failure>) -> Signal<Value, Failure> {
        deferred {
            let delivered = Atomic(value: false)
            return signal |> beforeNext { _ in delivered.swap(true) } |> afterDisposed {
                if !delivered.with({ $0 }) { self.end() }
            }
        }
    }

    public func commit(scheduled: Bool) -> AnalyticsRecordingSubmission? {
        return journey.commit(scheduled: scheduled)
    }

    public func step(_ step: AnalyticsRecordingJourney.Spec.Step) {
        journey.preparationStep(step)
    }

    public func cancel() {
        journey.cancelPreparation()
    }

    public func fail(_ reason: AnalyticsRecordingJourney.Spec.LastBlocker) {
        journey.failPreparation(reason)
    }

    public func end() {
        journey.endPreparation()
    }

    deinit {
        end()
    }
}
