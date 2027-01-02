import Foundation

public enum AnalyticsStickerSubmissionResult {
    case accepted
    case retryableFailure(AnalyticsFlows.StickersEdit.LastBlocker)
    case terminalFailure(AnalyticsFlows.StickersEdit.LastBlocker)
}

public final class AnalyticsStickerJourney: AnalyticsRuledJourney {
    public typealias Spec = AnalyticsFlows.StickersEdit

    let scope: AnalyticsScope?
    var flow: AnalyticsFlow<Spec>?
    var state: [UInt8] = []

    public init(context: AnalyticsContext, entry: Spec.EntryPoint, via: AnalyticsValues.Via? = nil, source: AnalyticsScreen? = nil) {
        scope = Self.eligibleScope(for: context, source: source)
        start(context: context, source: source, prepare: {
            $0.set(entryPoint: entry)
            $0.set(via: via)
            $0.set(retryCount: ._0)
            $0.step(.attempt)
        }, activate: { _ in
            apply(4, 0, text: entry.rawValue)
        })
    }

    @discardableResult
    private func run(_ event: UInt8, _ bytes: [UInt8] = [], text: String? = nil) -> UInt8? {
        scope?.perform { apply(4, event, [], bytes, text: text) } ?? nil
    }

    private func end(_ event: UInt8, _ bytes: [UInt8] = []) { scope?.policy.sync { _ = apply(4, event, [], bytes) } }

    public func imageSelected() { run(1) }
    public func editorShown() { run(2) }
    public func editorApplied(mode: Spec.ImageMode) { run(3, text: mode.rawValue) }
    public func existingStickerSelected() { run(4) }

    public func chooseDestination(_ destination: Spec.Destination) {
        scope?.perform {
            guard apply(4, 5, text: destination.rawValue) != nil, scope?.isValid == true else { return }
            apply(4, 6, text: destination.rawValue)
        }
    }

    public func nameAccepted() { run(7) }
    public func cancelNaming() { run(8) }
    public func blocked(_ reason: Spec.LastBlocker) { run(9, text: reason.rawValue) }
    public func fail(_ reason: Spec.LastBlocker) { run(10, text: reason.rawValue) }

    public func prepareSend() -> AnalyticsStickerSendRequest? {
        scope?.perform {
            guard apply(4, 11) != nil, scope?.isValid == true, let before = apply(4, 12) else { return nil }
            return AnalyticsStickerSendRequest(journey: self, attempt: Int(before) + 1)
        } ?? nil
    }

    fileprivate func sendStep(_ step: Spec.Step, attempt: Int) { run(13, [UInt8(attempt - 1)], text: step.rawValue) }

    fileprivate func commitSend(attempt: Int, scheduled: Bool, silent: Bool) -> AnalyticsStickerSubmission? {
        submission { apply(4, 14, [], [UInt8(attempt - 1), scheduled ? 1 : 0, silent ? 1 : 0]) }
    }

    fileprivate func cancelSend(attempt: Int) { run(17, [UInt8(attempt - 1)]) }
    fileprivate func failSend(_ reason: Spec.LastBlocker, attempt: Int) { run(18, [UInt8(attempt - 1)], text: reason.rawValue) }
    fileprivate func endSend(attempt: Int) { end(19, [UInt8(attempt - 1)]) }

    fileprivate func restrictSend(to context: AnalyticsContext, attempt: Int) {
        restrictScope(to: context) { apply(4, 20, [], [UInt8(attempt - 1)]) != nil }
    }

    public func beginSubmission() -> AnalyticsStickerSubmission? {
        submission { apply(4, 15) }
    }

    private func submission(_ begin: () -> UInt8?) -> AnalyticsStickerSubmission? {
        scope?.perform {
            guard begin() != nil, scope?.isValid == true, let last = apply(4, 16) else { return nil }
            return AnalyticsStickerSubmission(journey: self, attempt: Int(last) + 1)
        } ?? nil
    }

    fileprivate func resolve(attempt: Int, buildResult: () -> AnalyticsStickerSubmissionResult?) {
        scope?.perform {
            guard apply(4, 21, [], [UInt8(attempt - 1)]) != nil else { return }
            let (result, reason): (UInt8, Spec.LastBlocker?) = switch buildResult() {
            case nil: (0, nil)
            case .accepted?: (1, nil)
            case let .retryableFailure(reason)?: (2, reason)
            case let .terminalFailure(reason)?: (3, reason)
            }
            guard scope?.isValid == true else { return }
            apply(4, 22, [], [UInt8(attempt - 1), result], text: reason?.rawValue)
        }
    }

    fileprivate func end(attempt: Int) { end(23, [UInt8(attempt - 1)]) }
    public func cancel() { run(24) }
    public func endInteraction() { end(25) }
    public func endEditor() { end(26) }
    public func discard() {
        endObservation()
    }

    func revokeAnalytics() {
        resetFlow()
        state = []
    }

    var retainedStateCount: Int {
        retained([], extra: state.isEmpty ? 0 : 2 + state[2 ... 3].filter { $0 != 0 }.count + state[4].nonzeroBitCount)
    }

    deinit {
        discard()
    }
}

public final class AnalyticsStickerSubmission: AnalyticsJourneyHandle<AnalyticsStickerJourney> {
    public func complete(buildResult: () -> AnalyticsStickerSubmissionResult?) {
        journey.resolve(attempt: attempt, buildResult: buildResult)
    }

    public func end() {
        journey.end(attempt: attempt)
    }

    deinit {
        end()
    }
}

public final class AnalyticsStickerSendRequest: AnalyticsJourneyHandle<AnalyticsStickerJourney> {
    public func restrict(to context: AnalyticsContext) {
        journey.restrictSend(to: context, attempt: attempt)
    }

    public func step(_ step: AnalyticsStickerJourney.Spec.Step) {
        journey.sendStep(step, attempt: attempt)
    }

    public func commit(scheduled: Bool, silent: Bool) -> AnalyticsStickerSubmission? {
        return journey.commitSend(attempt: attempt, scheduled: scheduled, silent: silent)
    }

    public func cancel() {
        journey.cancelSend(attempt: attempt)
    }

    public func fail(_ reason: AnalyticsStickerJourney.Spec.LastBlocker) {
        journey.failSend(reason, attempt: attempt)
    }

    public func end() {
        journey.endSend(attempt: attempt)
    }

    deinit {
        end()
    }
}
