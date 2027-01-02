
public final class AnalyticsMediaEditJourney: AnalyticsRuledJourney {
    public typealias Spec = AnalyticsFlows.ChatMediaEdit

    public enum Result {
        case applied
        case failed(Spec.LastBlocker)
    }

    let scope: AnalyticsScope?
    var flow: AnalyticsFlow<Spec>?
    var state: [UInt8] = []

    public init(context: AnalyticsContext, entry: Spec.EntryPoint, mode: Spec.MediaMode, source: AnalyticsScreen? = nil) {
        scope = Self.eligibleScope(for: context, source: source)
        start(context: context, source: source, prepare: {
            $0.set(entryPoint: entry)
            $0.set(mediaMode: mode)
            $0.set(replacementCount: ._0)
            $0.set(retryCount: ._0)
        }, activate: { _ in
            apply(5, 0)
        })
    }

    @discardableResult
    private func run(_ event: UInt8, _ bytes: [UInt8] = [], text: String? = nil) -> UInt8? {
        scope?.perform { apply(5, event, [], bytes, text: text) } ?? nil
    }

    private func end(_ event: UInt8, _ bytes: [UInt8] = []) { scope?.policy.sync { _ = apply(5, event, [], bytes) } }

    private static func number(of token: Int) -> [UInt8] {
        let token = UInt16(exactly: token) ?? 0
        return [UInt8(truncatingIfNeeded: token), UInt8(token >> 8)]
    }

    public func beginReplacement(entry: Spec.EntryPoint, mode: Spec.MediaMode) -> Int? {
        scope?.perform { () -> Int? in
            apply(5, 1)
            guard apply(5, 2) != nil else { return nil }
            var bytes: [UInt8] = []
            bytes.append(counted: entry.rawValue.utf8)
            apply(5, 3, [], bytes, text: mode.rawValue)
            return apply(5, 17).map { Int($0) + 1 } ?? 0
        } ?? nil
    }

    public func rejectedReplacement(entry: Spec.EntryPoint, reason: Spec.LastBlocker) {
        scope?.perform {
            guard apply(5, 4, text: entry.rawValue) != nil else { return }
            blocked(reason)
        }
    }

    public func failedReplacement(_ token: Int, reason: Spec.LastBlocker) { run(6, Self.number(of: token), text: reason.rawValue) }
    public func appliedReplacement(_ token: Int) { run(7, Self.number(of: token)) }
    public func cancelledSelection(_ token: Int) { run(8, Self.number(of: token)) }
    public func blocked(_ reason: Spec.LastBlocker) { run(5, text: reason.rawValue) }

    public func beginSubmission(scheduled: Bool, allowsRetry: Bool) -> AnalyticsMediaEditSubmission? {
        scope?.perform { () -> AnalyticsMediaEditSubmission? in
            guard apply(5, 9, [scheduled, allowsRetry]) != nil else { return nil }
            return AnalyticsMediaEditSubmission(journey: self, attempt: apply(5, 18).map { Int($0) + 1 } ?? 0)
        } ?? nil
    }

    public func endEditing() { end(10) }
    public func cancelSubmission() { run(11) }
    public func cancel() { run(12) }

    public func discard() {
        endObservation()
    }

    fileprivate func complete(attempt: Int, buildResult: () -> Result?) {
        scope?.perform {
            guard apply(5, 13, [], [UInt8(truncatingIfNeeded: attempt - 1)]) != nil else { return }
            let (result, reason): (UInt8, Spec.LastBlocker?) = switch buildResult() {
            case nil: (0, nil)
            case .applied?: (1, nil)
            case let .failed(reason)?: (2, reason)
            }
            guard scope?.isValid == true else { return }
            if apply(5, 14, [], [UInt8(truncatingIfNeeded: attempt - 1), result], text: reason?.rawValue) != nil {
                apply(5, 15)
            }
        }
    }

    fileprivate func end(attempt: Int) { end(16, [UInt8(truncatingIfNeeded: attempt - 1)]) }

    func revokeAnalytics() {
        resetFlow()
        state = []
    }

    deinit {
        discard()
    }
}

public final class AnalyticsMediaEditSubmission: AnalyticsJourneyHandle<AnalyticsMediaEditJourney> {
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
