import Foundation

public final class AnalyticsForwardPickerJourney: AnalyticsFlowJourney {
    public typealias Spec = AnalyticsFlows.ChatForwardPicker
    public enum Navigation { case forum, community, back }
    private enum Stage { case loading, ready, picker, submitting }
    let scope: AnalyticsScope?
    var flow: AnalyticsFlow<Spec>?
    private var stage: Stage?
    private var retryPending = false
    private var retryCount = 0
    private var submission: UUID?
    private var searched = false

    public convenience init(context: AnalyticsContext, entry: Spec.EntryPoint) {
        self.init(context: context, entry: entry, sourceLookup: false)
    }

    public init(context: AnalyticsContext, entry: Spec.EntryPoint, sourceLookup: Bool) {
        scope = context.isExcluded ? nil : context.scope
        scope?.perform {
            guard let analytics = context.analytics else { return }
            let flow = AnalyticsFlow<Spec>(analytics: analytics, scope: scope)
            flow.set(entryPoint: entry)
            flow.set(retryCount: ._0)
            flow.set(searchUsed: false)
            flow.set(sourceLookup: sourceLookup)
            guard scope?.isValid == true else { return }
            self.flow = flow
            stage = sourceLookup ? .loading : .ready
            scope?.observe(self)
            if sourceLookup { flow.step(.lookupSource) }
        }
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

    public func restrict(to context: AnalyticsContext) {
        scope?.policy.sync {
            if context.isExcluded || context.scope !== scope { discard() }
        }
    }

    public func sourceUnavailable() {
        scope?.perform {
            guard stage == .loading else { return }
            finish(step: .sourceUnavailable) { $0.set(result: .sourceUnavailable) }
        }
    }

    public func pickerOpened() {
        scope?.perform {
            guard stage == .ready else { return }
            stage = .picker
            flow?.step(.openPicker)
        }
    }

    public func searchUsed(if hasQuery: @autoclosure () -> Bool = true) {
        scope?.perform {
            guard stage == .picker, !searched, hasQuery() else { return }
            searched = true
            flow?.set(searchUsed: true)
            flow?.step(.search)
        }
    }

    public func navigated(_ navigation: Navigation) {
        scope?.perform {
            guard stage == .picker else { return }
            switch navigation {
            case .forum: flow?.step(.openForum)
            case .community: flow?.step(.openCommunity)
            case .back: flow?.step(.back)
            }
        }
    }

    public func beginSubmission(topic: Bool, activation: Spec.Activation? = nil) -> () -> Void {
        var submission: UUID?
        scope?.perform {
            guard stage == .picker else { return }
            if retryPending {
                retryPending = false
                retryCount = min(retryCount + 1, 4)
                flow?.set(retryCount: retryCount == 1 ? ._1 : retryCount < 4 ? ._2_3 : ._4_plus)
                flow?.step(.retry)
            }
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
            self.scope?.policy.sync {
                guard self.submission == submission, self.stage == .submitting else { return }
                self.discard()
            }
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
        scope?.perform {
            guard stage == .submitting else { return }
            let step: Spec.Step = switch result {
            case .draftPrepared: .draftPrepared
            case .destinationReady: .destinationReady
            case .accepted: .accepted
            case .partiallyAccepted: .partiallyAccepted
            case .rejected: .rejected
            case .acceptanceUnknown: .acceptanceUnknown
            case .sourceUnavailable: .sourceUnavailable
            case .targetUnavailable: .targetUnavailable
            }
            finish(step: step, result == .draftPrepared || result == .destinationReady || result == .accepted ? .success : .fail) { $0.set(result: result) }
        }
    }

    public func cancel() {
        scope?.perform {
            guard stage == .picker || stage == .submitting else { return }
            finish(step: .cancel, .cancelled)
        }
    }

    public func discard() {
        endObservation()
    }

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
