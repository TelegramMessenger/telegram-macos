import Foundation

public final class AnalyticsForwardPickerJourney: AnalyticsRetryFlowJourney {
    public typealias Spec = AnalyticsFlows.ChatForwardPicker
    public enum Navigation { case forum, community, back }
    enum Stage { case loading, ready, picker, submitting }
    let scope: AnalyticsScope?
    var flow: AnalyticsFlow<Spec>?
    var stage: Stage?
    var retryPending = false
    var retryCount = 0
    private var submission: UUID?
    private var searched = false

    public convenience init(context: AnalyticsContext, entry: Spec.EntryPoint) {
        self.init(context: context, entry: entry, sourceLookup: false)
    }

    public init(context: AnalyticsContext, entry: Spec.EntryPoint, sourceLookup: Bool) {
        scope = Self.eligibleScope(for: context)
        start(context: context, prepare: {
            $0.set(entryPoint: entry)
            $0.set(retryCount: ._0)
            $0.set(searchUsed: false)
            $0.set(sourceLookup: sourceLookup)
        }, activate: { flow in
            stage = sourceLookup ? .loading : .ready
            if sourceLookup { flow.step(.lookupSource) }
        })
    }

    public func sourceReady(coverage: @autoclosure () -> Spec.SourceCoverage? = nil) {
        scope?.perform {
            guard stage == .loading else { return }
            let value = coverage()
            guard stage == .loading, scope?.isValid == true else { return }
            stage = .ready
            flow?.set(sourceCoverage: value)
            flow?.step(.sourceReady)
        }
    }

    public func restrict(to context: AnalyticsContext) { restrictScope(to: context) }
    public func sourceUnavailable() { finishResult(from: .loading, param: .result, result: Spec.Result.sourceUnavailable, outcome: .fail) }
    public func pickerOpened() { transition(from: .ready, to: .picker, step: .openPicker) }

    public func searchUsed(if hasQuery: @autoclosure () -> Bool = true) {
        scope?.perform {
            guard stage == .picker, !searched, hasQuery(), stage == .picker, scope?.isValid == true else { return }
            searched = true
            flow?.set(searchUsed: true)
            flow?.step(.search)
        }
    }

    public func navigated(_ navigation: Navigation) {
        let target: Spec.Step = navigation == .forum ? .openForum : navigation == .community ? .openCommunity : .back
        step(in: .picker, target)
    }

    public func beginSubmission(topic: Bool, activation: Spec.Activation? = nil) -> () -> Void {
        var submission: UUID?
        scope?.perform {
            guard stage == .picker else { return }
            consumeRetry(param: .retryCount, step: .retry)
            guard stage == .picker, scope?.isValid == true else { return }
            stage = .submitting
            let identity = UUID()
            self.submission = identity
            submission = identity
            flow?.set(destination: topic ? .topic : .chat)
            flow?.set(activation: activation)
            flow?.step(topic ? .chooseTopic : .chooseChat)
        }
        return { [weak self] in
            guard let self, let submission else { return }
            self.discardIf { self.submission == submission && self.stage == .submitting }
        }
    }

    public func blocked(_ reason: Spec.LastBlocker) {
        scope?.perform {
            guard stage == .picker || stage == .submitting else { return }
            stage = .picker
            submission = nil
            retryPending = true
            flow?.set(lastBlocker: reason)
            flow?.step(.blocked)
        }
    }

    public func operationFailed() {
        scope?.perform {
            if stage == .submitting { blocked(.operationFailed) }
        }
    }

    public func complete(_ result: Spec.Result) {
        let outcome: AnalyticsFlowOutcome = result == .draftPrepared || result == .destinationReady || result == .accepted ? .success : .fail
        finishResult(from: .submitting, param: .result, result: result, outcome: outcome)
    }

    public func cancel() { finishStep(when: { stage == .picker || stage == .submitting }, step: .cancel, outcome: .cancelled) }
    public func discard() { endObservation() }

    func revokeAnalytics() {
        flow?.discard()
        flow = nil
        stage = nil
        retryPending = false
        retryCount = 0
        submission = nil
        searched = false
    }

    var retainedStateCount: Int { retained([stage != nil, retryPending, retryCount != 0, submission != nil, searched]) }

    deinit { discard() }
}
