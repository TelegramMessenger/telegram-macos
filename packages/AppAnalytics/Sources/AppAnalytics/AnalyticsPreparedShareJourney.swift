public final class AnalyticsPreparedShareJourney: AnalyticsStagedFlowJourney {
    public typealias Spec = AnalyticsFlows.BotPreparedShare

    public enum PickerResult {
        case accepted
        case partiallyAccepted
        case rejected
        case unknown
        case cancelled
        case notAccepted
    }

    enum Stage {
        case loading
        case prepared
        case preview
        case picker
    }

    let scope: AnalyticsScope?
    var flow: AnalyticsFlow<Spec>?
    var stage: Stage?

    public init(context: AnalyticsContext) {
        scope = Self.eligibleScope(for: context, source: .botMiniApp)
        start(context: context, source: .botMiniApp, prepare: {
            $0.set(entryPoint: .miniAppRequest)
            $0.step(.request)
        }, activate: { _ in
            stage = .loading
        })
    }

    public func metadataReady() { transition(from: .loading, to: .prepared, step: .metadataReady) }
    public func previewOpened() { transition(from: .prepared, to: .preview, step: .openPreview) }
    public func pickerOpened() { transition(from: .preview, to: .picker, step: .openPicker) }
    public func metadataUnavailable() { finishResult(from: .loading, param: .result, result: Spec.Result.metadataUnavailable, outcome: .fail) }

    public func pickerFinished(result: PickerResult) {
        switch result {
        case .accepted: finishResult(from: .picker, param: .result, result: Spec.Result.accepted, outcome: .success)
        case .partiallyAccepted: finishResult(from: .picker, param: .result, result: Spec.Result.partiallyAccepted, outcome: .fail)
        case .rejected: finishResult(from: .picker, param: .result, result: Spec.Result.rejected, outcome: .fail)
        case .unknown: finishResult(from: .picker, param: .result, result: Spec.Result.acceptanceUnknown, outcome: .fail)
        case .notAccepted: finishResult(from: .picker, param: .result, result: Spec.Result.notAccepted, outcome: .fail)
        case .cancelled: finishStep(from: .picker, step: .cancelPicker, outcome: .cancelled)
        }
    }

    public func cancelPreview() { finishStep(when: { stage == .preview || stage == .picker }, step: .cancelPreview, outcome: .cancelled) }
    public func discard() { endObservation() }

    func revokeAnalytics() {
        flow?.discard()
        flow = nil
        stage = nil
    }

    var retainedStateCount: Int { retained([stage != nil]) }

    deinit { discard() }
}
