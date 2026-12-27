
public final class AnalyticsMediaEditJourney: AnalyticsRetryFlowJourney {
    public typealias Spec = AnalyticsFlows.ChatMediaEdit

    public enum Result {
        case applied
        case failed(Spec.LastBlocker)
    }

    enum Stage {
        case editing
        case submitting
    }

    let scope: AnalyticsScope?
    var flow: AnalyticsFlow<Spec>?
    var stage: Stage?
    var retryPending = false
    var retryCount = 0
    private var generation = 0
    private var pendingReplacement: Int?
    private var pendingMode: Spec.MediaMode?
    private var pendingEntry: Spec.EntryPoint?
    private var replacementCount = 0
    private var attempt = 0
    private var allowsRetry = false
    private var editingActive = true

    public init(context: AnalyticsContext, entry: Spec.EntryPoint, mode: Spec.MediaMode, source: AnalyticsScreen? = nil) {
        scope = Self.eligibleScope(for: context, source: source)
        start(context: context, source: source, prepare: {
            $0.set(entryPoint: entry)
            $0.set(mediaMode: mode)
            $0.set(replacementCount: ._0)
            $0.set(retryCount: ._0)
        }, activate: { _ in
            stage = .editing
        })
    }

    public func beginReplacement(entry: Spec.EntryPoint, mode: Spec.MediaMode) -> Int? {
        scope?.perform { () -> Int? in
            if stage == .submitting, allowsRetry, editingActive {
                stage = .editing
                retryPending = true
                flow?.step(.supersedeSubmission)
            }
            guard stage == .editing else { return nil }
            guard generation < 256 else {
                discard()
                return nil
            }
            if pendingReplacement != nil {
                flow?.step(.supersedeReplacement)
            }
            generation += 1
            pendingReplacement = generation
            pendingMode = mode
            pendingEntry = entry
            recordEntry(entry)
            return generation
        } ?? nil
    }

    public func rejectedReplacement(entry: Spec.EntryPoint, reason: Spec.LastBlocker) {
        scope?.perform {
            guard stage == .editing else { return }
            guard generation < 256 else { discard(); return }
            generation += 1
            recordEntry(entry)
            blocked(reason)
        }
    }

    public func failedReplacement(_ token: Int, reason: Spec.LastBlocker) {
        scope?.perform {
            guard stage == .editing, pendingReplacement == token else { return }
            clearPending()
            blocked(reason)
        }
    }

    private func recordEntry(_ entry: Spec.EntryPoint) {
        switch entry {
        case .clipboard: flow?.step(.paste)
        case .dropTarget: flow?.step(.drop)
        case .replacementPicker: flow?.step(.openPicker)
        case .attachment: flow?.step(.attach)
        case .photoEditor: flow?.step(.openEditor)
        }
    }

    public func appliedReplacement(_ token: Int) {
        scope?.perform {
            guard stage == .editing, pendingReplacement == token else { return }
            let mode = pendingMode
            clearPending()
            if let mode { flow?.set(mediaMode: mode) }
            replacementCount += 1
            flow?.setValue(.replacementCount, .string(Self.countBucket(replacementCount)))
            flow?.step(.applyReplacement)
        }
    }

    public func cancelledSelection(_ token: Int) {
        scope?.perform {
            guard stage == .editing, pendingReplacement == token else { return }
            let entry = pendingEntry
            clearPending()
            flow?.step(entry == .photoEditor ? .cancelEditor : .cancelSelection)
        }
    }

    public func blocked(_ reason: Spec.LastBlocker) {
        scope?.perform {
            guard stage == .editing else { return }
            retryPending = true
            flow?.set(lastBlocker: reason)
            flow?.step(.blocked)
        }
    }

    public func beginSubmission(scheduled: Bool, allowsRetry: Bool) -> AnalyticsMediaEditSubmission? {
        scope?.perform { () -> AnalyticsMediaEditSubmission? in
            guard stage == .editing else { return nil }
            guard pendingReplacement == nil, replacementCount > 0, attempt < 256 else {
                discard()
                return nil
            }
            stage = .submitting
            attempt += 1
            self.allowsRetry = allowsRetry
            consumeRetry(param: .retryCount, step: .retry)
            flow?.set(scheduled: scheduled)
            flow?.step(.submit)
            return AnalyticsMediaEditSubmission(journey: self, attempt: attempt)
        } ?? nil
    }

    public func endEditing() {
        scope?.policy.sync {
            editingActive = false
            if stage != .submitting { discard() }
        }
    }

    public func cancelSubmission() {
        transition(when: { stage == .submitting && allowsRetry && editingActive }, to: .editing, step: .cancelSubmission) { _ in
            retryPending = true
        }
    }

    public func cancel() {
        finishStep(from: .editing, step: .cancel, outcome: .cancelled)
    }

    public func discard() {
        endObservation()
    }

    fileprivate func complete(attempt: Int, buildResult: () -> Result?) {
        scope?.perform {
            guard stage == .submitting, self.attempt == attempt else { return }
            let result = buildResult()
            guard stage == .submitting, self.attempt == attempt, scope?.isValid == true else { return }
            switch result {
            case .applied?:
                finish(step: .applied, .success)
            case let .failed(reason)?:
                if allowsRetry && editingActive {
                    flow?.set(lastBlocker: reason)
                    flow?.step(.rejected)
                    stage = .editing
                    retryPending = true
                } else {
                    finish(step: .rejected) { $0.set(lastBlocker: reason) }
                }
            case nil:
                discard()
            }
        }
    }

    fileprivate func end(attempt: Int) {
        discardIf { stage == .submitting && self.attempt == attempt }
    }

    private func clearPending() {
        pendingReplacement = nil
        pendingMode = nil
        pendingEntry = nil
    }

    func revokeAnalytics() {
        resetRetryFlow()
        clearPending()
        generation = 0
        replacementCount = 0
        attempt = 0
        allowsRetry = false
        editingActive = false
    }

    deinit {
        discard()
    }
}

public final class AnalyticsMediaEditSubmission {
    private let journey: AnalyticsMediaEditJourney
    private let attempt: Int

    fileprivate init(journey: AnalyticsMediaEditJourney, attempt: Int) {
        self.journey = journey
        self.attempt = attempt
    }

    public func complete(buildResult: () -> AnalyticsMediaEditJourney.Result?) {
        journey.complete(attempt: attempt, buildResult: buildResult)
    }

    public func discard() {
        journey.end(attempt: attempt)
    }

    deinit {
        journey.end(attempt: attempt)
    }
}
