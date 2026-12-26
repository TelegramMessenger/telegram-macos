public final class AnalyticsShareJourney: AnalyticsRetryFlowJourney {
    public typealias Spec = AnalyticsFlows.ChatShare

    public enum Result {
        case accepted
        case partiallyAccepted
        case rejected
        case unknown
    }

    enum Stage {
        case loading
        case ready
        case picker
        case submitting
    }

    let scope: AnalyticsScope?
    var flow: AnalyticsFlow<Spec>?
    var stage: Stage?
    var retryPending = false
    var retryCount = 0
    private var confirmationOpen = false

    public init(context: AnalyticsContext, entry: Spec.EntryPoint, source: AnalyticsScreen? = nil) {
        scope = Self.eligibleScope(for: context, source: source)
        start(context: context, source: source, prepare: {
            $0.set(entryPoint: entry)
            $0.set(retryCount: ._0)
            $0.step(.request)
        }, activate: { _ in
            stage = entry == .profileContact ? .loading : .ready
        })
    }

    public func sourceReady() { transition(from: .loading, to: .ready, step: .sourceReady) }
    public func sourceUnavailable() { finishResult(from: .loading, param: .result, result: Spec.Result.sourceUnavailable, outcome: .fail) }
    public func pickerOpened() { transition(from: .ready, to: .picker, step: .openPicker) }

    public func submitted() {
        scope?.perform {
            guard stage == .picker, !confirmationOpen else { return }
            consumeRetry(param: .retryCount, step: .retry)
            guard stage == .picker, scope?.isValid == true else { return }
            stage = .submitting
            flow?.step(.submit)
        }
    }

    public func blocked(_ reason: Spec.LastBlocker) {
        scope?.perform {
            guard stage == .picker else { return }
            retryPending = true
            flow?.set(lastBlocker: reason)
            flow?.step(.blocked)
        }
    }

    public func retryIfBlocked() {
        scope?.perform {
            guard stage == .picker, !confirmationOpen else { return }
            consumeRetry(param: .retryCount, step: .retry)
        }
    }

    public func paymentConfirmationOpened() {
        scope?.perform {
            guard stage == .picker, !confirmationOpen else { return }
            confirmationOpen = true
            flow?.step(.openPaymentConfirmation)
        }
    }

    public func paymentConfirmationResolved(confirmed: Bool) {
        scope?.perform {
            guard stage == .picker, confirmationOpen else { return }
            confirmationOpen = false
            if !confirmed { retryPending = true }
            flow?.step(confirmed ? .confirmPayment : .cancelPaymentConfirmation)
        }
    }

    public func paymentConfirmationEnded() { discardIf { confirmationOpen } }
    public func topUpOpened() { step(in: .picker, .openTopUp) }

    public func complete(_ result: Result) {
        let spec: Spec.Result
        switch result {
        case .accepted: spec = .accepted
        case .partiallyAccepted: spec = .partiallyAccepted
        case .rejected: spec = .rejected
        case .unknown: spec = .acceptanceUnknown
        }
        finishResult(from: .submitting, param: .result, result: spec, outcome: result == .accepted ? .success : .fail)
    }

    public func cancel() { finishStep(when: { stage == .picker || stage == .submitting }, step: .cancel, outcome: .cancelled) }
    public func submissionEnded() { discardIf { stage == .submitting } }
    public func discard() { endObservation() }

    func revokeAnalytics() {
        flow?.discard()
        flow = nil
        stage = nil
        retryPending = false
        retryCount = 0
        confirmationOpen = false
    }

    var retainedStateCount: Int { retained([stage != nil, retryPending, retryCount != 0, confirmationOpen]) }

    deinit { discard() }
}
