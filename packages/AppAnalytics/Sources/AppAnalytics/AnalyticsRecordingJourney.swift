import SwiftSignalKit

public enum AnalyticsRecordingEnqueueResult {
    case accepted
    case partiallyAccepted
    case rejected
}

public final class AnalyticsRecordingJourney: AnalyticsStagedFlowJourney {
    public typealias Spec = AnalyticsFlows.ChatRecording

    enum Stage {
        case attempt
        case recording
        case paused
        case transcribing
        case preparingMedia
        case preparingText
        case submittingMedia
        case submittingText
    }

    let scope: AnalyticsScope?
    var flow: AnalyticsFlow<Spec>?
    var stage: Stage?
    private var kind: Spec.RecordingKind?
    private var locked = false
    private var reviewed = false
    private var pendingTrimChange = false
    private var oneTime = false

    public init(context: AnalyticsContext, kind: Spec.RecordingKind, surface: Spec.Surface, initialMode: Spec.InitialMode, via: AnalyticsValues.Via? = nil, source: AnalyticsScreen? = nil) {
        self.scope = Self.eligibleScope(for: context, source: source)
        start(context: context, source: source, prepare: {
            $0.set(recordingKind: kind)
            $0.set(surface: surface)
            $0.set(initialMode: initialMode)
            $0.set(via: via)
            $0.step(.attempt)
        }, activate: { _ in
            self.kind = kind
            self.locked = initialMode == .locked
            self.stage = .attempt
        })
    }

    fileprivate func restrict(to context: AnalyticsContext) { restrictScope(to: context) }

    public func permissionResolved(granted: Bool) {
        scope?.perform {
            guard stage == .attempt || stage == .transcribing else { return }
            flow?.step(granted ? .permissionGranted : .permissionDenied)
        }
    }

    public func started() { transition(from: .attempt, to: .recording, step: .start) }

    public func lock() {
        scope?.perform {
            guard stage == .recording, !locked else { return }
            locked = true
            flow?.step(.lock)
        }
    }

    public func paused() {
        transition(when: { stage == .recording }, to: .paused, step: .pause) { _ in
            reviewed = false
            pendingTrimChange = false
        }
    }

    public func previewReady() {
        scope?.perform {
            guard stage == .paused, !reviewed else { return }
            reviewed = true
            flow?.step(.review)
        }
    }

    public func trimChanged(changed: @autoclosure () -> Bool, committed: Bool) {
        scope?.perform {
            guard stage == .paused, reviewed else { return }
            let changed = pendingTrimChange || changed()
            guard stage == .paused, reviewed, scope?.isValid == true else { return }
            pendingTrimChange = changed
            if committed {
                if pendingTrimChange { trimApplied() }
                pendingTrimChange = false
            }
        }
    }

    public func trimApplied() {
        scope?.perform {
            guard stage == .paused, reviewed else { return }
            flow?.step(.trim)
        }
    }

    public func resumed() {
        transition(when: { stage == .paused }, to: .recording, step: .resume) { _ in
            reviewed = false
            pendingTrimChange = false
        }
    }

    public func setOneTime(_ value: Bool) {
        scope?.perform {
            guard stage == .recording || stage == .paused, oneTime != value else { return }
            oneTime = value
            flow?.set(oneTime: value)
            flow?.step(value ? .oneTimeOn : .oneTimeOff)
        }
    }

    public func beginTranscription() {
        transition(when: { kind == .voice && (stage == .recording || stage == .paused) }, to: .transcribing, step: .transcribe) {
            reviewed = false
            pendingTrimChange = false
            oneTime = false
            $0.set(oneTime: nil)
        }
    }

    public func draftInserted() {
        finishStep(from: .transcribing, step: .draftInserted, outcome: .success) { $0.set(result: .draftInserted) }
    }

    public func step(_ step: Spec.Step) {
        scope?.perform {
            guard isInteractive else { return }
            switch step {
            case .openConfirmation, .cancelConfirmation:
                flow?.step(step)
            case .openSchedule, .cancelSchedule:
                guard stage != .attempt else { return }
                flow?.step(step)
            default:
                break
            }
        }
    }

    public func blocked(_ reason: Spec.LastBlocker) {
        scope?.perform {
            guard isInteractive else { return }
            flow?.set(lastBlocker: reason)
            flow?.step(.blocked)
        }
    }

    public func fail(_ reason: Spec.LastBlocker) {
        finishStep(when: { isInteractive || isPreparing }, step: .blocked, outcome: .fail) { $0.set(lastBlocker: reason) }
    }

    public func cancel() { finishStep(when: { isInteractive }, step: .cancel, outcome: .cancelled) }

    public func prepareSubmission(via: Spec.SubmitVia) -> AnalyticsRecordingRequest? {
        scope?.perform {
            guard stage == .recording || stage == .paused || stage == .transcribing else { return nil }
            if via == .durationLimit, kind != .video || stage != .recording {
                return nil
            }
            let isText = stage == .transcribing
            stage = isText ? .preparingText : .preparingMedia
            pendingTrimChange = false
            flow?.set(submitVia: via)
            flow?.set(oneTime: isText ? nil : oneTime)
            flow?.step(.prepareSubmission)
            return AnalyticsRecordingRequest(journey: self)
        } ?? nil
    }

    fileprivate func commit(scheduled: Bool) -> AnalyticsRecordingSubmission? {
        scope?.perform {
            guard isPreparing else { return nil }
            stage = stage == .preparingText ? .submittingText : .submittingMedia
            flow?.set(scheduled: scheduled)
            flow?.step(.submit)
            return AnalyticsRecordingSubmission(journey: self)
        } ?? nil
    }

    fileprivate func preparationStep(_ step: Spec.Step) {
        scope?.perform {
            guard isPreparing else { return }
            switch step {
            case .openSchedule, .cancelSchedule, .openConfirmation, .cancelConfirmation:
                flow?.step(step)
            default:
                break
            }
        }
    }

    fileprivate func cancelPreparation() { finishStep(when: { isPreparing }, step: .cancel, outcome: .cancelled) }
    fileprivate func failPreparation(_ reason: Spec.LastBlocker) { finishStep(when: { isPreparing }, step: .blocked, outcome: .fail) { $0.set(lastBlocker: reason) } }
    fileprivate func endPreparation() { discardIf { isPreparing } }

    private var isPreparing: Bool {
        return stage == .preparingMedia || stage == .preparingText
    }

    fileprivate func resolve(_ buildResult: () -> AnalyticsRecordingEnqueueResult?) {
        scope?.perform {
            guard stage == .submittingMedia || stage == .submittingText else { return }
            let submittingStage = stage
            let result = buildResult()
            guard stage == submittingStage, scope?.isValid == true else { return }
            guard let result else {
                discard()
                return
            }
            switch result {
            case .accepted:
                finish(step: .accepted, .success) { $0.set(result: stage == .submittingText ? .textAccepted : .mediaAccepted) }
            case .partiallyAccepted:
                guard stage == .submittingText else { return discard() }
                finish(step: .partiallyAccepted) {
                    $0.set(result: .textPartiallyAccepted)
                    $0.set(lastBlocker: .enqueueRejected)
                }
            case .rejected:
                finish(step: .rejected) {
                    $0.set(result: .rejected)
                    $0.set(lastBlocker: .enqueueRejected)
                }
            }
        }
    }

    private var isInteractive: Bool {
        return stage != nil && !isPreparing && stage != .submittingMedia && stage != .submittingText
    }

    public func discard() {
        endObservation()
    }

    func revokeAnalytics() {
        resetStagedFlow()
        kind = nil
        locked = false
        reviewed = false
        pendingTrimChange = false
        oneTime = false
    }

    var retainedStateCount: Int { retained([stage != nil, kind != nil, locked, reviewed, pendingTrimChange, oneTime]) }

    deinit {
        discard()
    }
}

public final class AnalyticsRecordingSubmission {
    private let journey: AnalyticsRecordingJourney

    fileprivate init(journey: AnalyticsRecordingJourney) {
        self.journey = journey
    }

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


public final class AnalyticsRecordingRequest {
    private let journey: AnalyticsRecordingJourney

    fileprivate init(journey: AnalyticsRecordingJourney) {
        self.journey = journey
    }

    public func restrict(to context: AnalyticsContext) {
        journey.restrict(to: context)
    }

    public func observingPreparation<Value, Failure>(_ signal: Signal<Value, Failure>) -> Signal<Value, Failure> {
        return Signal { subscriber in
            let delivered = Atomic(value: false)
            let disposable = signal.start(next: { value in
                _ = delivered.swap(true)
                subscriber.putNext(value)
            }, error: { error in
                subscriber.putError(error)
            }, completed: {
                subscriber.putCompletion()
            })
            return ActionDisposable {
                disposable.dispose()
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
