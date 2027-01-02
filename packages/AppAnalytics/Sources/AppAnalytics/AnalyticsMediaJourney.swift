
private struct WeakAnalyticsMediaSubmissionGroup {
    weak var value: AnalyticsMediaSubmissionGroup?
}

public final class AnalyticsMediaJourney: AnalyticsRuledJourney {
    public typealias Spec = AnalyticsFlows.ChatMediaCompose

    let scope: AnalyticsScope?
    private let context: AnalyticsContext
    var flow: AnalyticsFlow<Spec>?
    var state: [UInt8] = []
    private var groups: [Int: WeakAnalyticsMediaSubmissionGroup] = [:]

    public init(context: AnalyticsContext, entry: Spec.EntryPoint, mode: Spec.MediaMode, via: AnalyticsValues.Via? = nil, source: AnalyticsScreen? = nil) {
        self.context = context
        self.scope = Self.eligibleScope(for: context, source: source)
        start(context: context, source: source, prepare: {
            $0.set(entryPoint: entry)
            $0.set(mediaMode: mode)
            $0.set(via: via)
            $0.set(attachmentCount: ._0)
            $0.set(retryCount: ._0)
            $0.step(.acquire)
        }, activate: { _ in
            apply(6, 0)
        })
    }

    private func run(_ event: UInt8, _ bytes: [UInt8] = [], text: String? = nil) {
        scope?.perform { _ = apply(6, event, [], bytes, text: text) }
    }

    private static func number(of part: Int) -> [UInt8] {
        let part = UInt16(exactly: part) ?? .max
        return [UInt8(truncatingIfNeeded: part), UInt8(part >> 8)]
    }

    public func restrict(to context: AnalyticsContext) { restrictScope(to: context) }

    public func selected(count: Int, mode: Spec.MediaMode) {
        scope?.perform {
            guard apply(6, 1, [count < 0], [UInt8(clamping: count)], text: mode.rawValue) != nil else { return }
            apply(6, 15)
        }
    }

    public func preparing() { run(2) }
    public func previewShown() { run(3) }
    public func step(_ step: Spec.Step) { run(4, text: step.rawValue) }
    public func blocked(_ reason: Spec.LastBlocker) { run(5, text: reason.rawValue) }
    public func retry() { run(6) }
    public func submissionBlocked(_ reason: Spec.LastBlocker) { run(7, text: reason.rawValue) }
    public func retrySubmissionIfBlocked() { run(8) }

    public func beginSubmission(parts: Int, via: Spec.SubmitVia, scheduled: Bool, silent: Bool) -> AnalyticsMediaSubmission? {
        scope?.perform { () -> AnalyticsMediaSubmission? in
            guard apply(6, 9, [scheduled, silent], Self.number(of: parts), text: via.rawValue) != nil else { return nil }
            return AnalyticsMediaSubmission(journey: self)
        } ?? nil
    }

    public func cancel() { run(10) }
    public func fail(_ reason: Spec.LastBlocker) { run(11, text: reason.rawValue) }

    fileprivate var submissionContext: AnalyticsContext {
        context.policy.sync {
            guard context.policy.accepts(scope), apply(6, 12) != nil else {
                return context.analytics?.unresolvedContext() ?? Analytics.shared.unresolvedContext()
            }
            return context
        }
    }

    public func discard() {
        endObservation()
    }

    fileprivate func complete(part: Int, result: Spec.SubmissionResult?) {
        run(14, Self.number(of: part), text: result?.rawValue ?? "")
    }

    fileprivate func skip(part: Int) {
        run(14, Self.number(of: part), text: "skipped")
    }

    fileprivate func group(part: Int, count: Int) -> AnalyticsMediaSubmissionGroup? {
        return scope?.perform { () -> AnalyticsMediaSubmissionGroup? in
            let size = UInt8(exactly: count) ?? .max
            guard groups[part] == nil, apply(6, 13, [], Self.number(of: part) + [size]) != nil else { return nil }
            let group = AnalyticsMediaSubmissionGroup(scope: scope, count: count, completion: { result in
                self.complete(part: part, result: result)
            })
            groups[part] = WeakAnalyticsMediaSubmissionGroup(value: group)
            return group
        } ?? nil
    }

    fileprivate static func aggregate<Results: Collection>(_ results: Results) -> Spec.SubmissionResult where Results.Element == Spec.SubmissionResult {
        if results.allSatisfy({ $0 == .accepted }) { return .accepted }
        return results.contains { $0 != .rejected } ? .partiallyAccepted : .rejected
    }

    func revokeAnalytics() {
        resetFlow()
        state = []
        let groups = self.groups.values.compactMap { $0.value }
        self.groups.removeAll()
        for group in groups {
            group.revokeAnalytics()
        }
    }

    var retainedStateCount: Int {
        retained([], extra: state.isEmpty ? 0 : 1 + Int(state[1]) + Int(state[2]) + Int(state[4]) + Int(state[5]) << 8 + Int(state[6]) + Int(state[7]) << 8)
    }

    deinit {
        discard()
    }
}

public final class AnalyticsMediaSubmission: AnalyticsJourneyHandle<AnalyticsMediaJourney> {
    public var context: AnalyticsContext { journey.submissionContext }

    public func restrict(to context: AnalyticsContext) {
        journey.restrict(to: context)
    }

    public func complete(part: Int, result: AnalyticsFlows.ChatMediaCompose.SubmissionResult?) {
        journey.complete(part: part, result: result)
    }

    public func skip(part: Int) {
        journey.skip(part: part)
    }

    public func group(part: Int, count: Int) -> AnalyticsMediaSubmissionGroup? {
        return journey.group(part: part, count: count)
    }

    public func discard() {
        journey.discard()
    }
}

public final class AnalyticsMediaSubmissionGroup: AnalyticsRevocable {
    public typealias Result = AnalyticsFlows.ChatMediaCompose.SubmissionResult
    private let scope: AnalyticsScope?
    private var count: Int
    private var results: [Int: Result] = [:]
    private var completion: ((Result?) -> Void)?

    fileprivate init(scope: AnalyticsScope?, count: Int, completion: @escaping (Result?) -> Void) {
        self.scope = scope
        self.count = count
        self.completion = completion
        scope?.observe(self)
    }

    public func complete(index: Int, result: Result?) {
        complete(index: index) { result }
    }

    public func complete(index: Int, buildResult: () -> Result?) {
        scope?.perform {
            guard completion != nil, results[index] == nil else { return }
            guard (0..<count).contains(index) else {
                finish(nil)
                return
            }
            let result = buildResult()
            guard scope?.isValid == true, completion != nil, results[index] == nil else { return }
            guard let result else {
                finish(nil)
                return
            }
            results[index] = result
            guard results.count == count else { return }
            finish(AnalyticsMediaJourney.aggregate(results.values))
        }
    }

    public func end() {
        scope?.perform { finish(nil) }
    }

    private func finish(_ result: Result?) {
        let completion = self.completion
        revokeAnalytics()
        scope?.removeObserver(self)
        completion?(result)
    }

    func revokeAnalytics() {
        completion = nil
        count = 0
        results.removeAll()
    }

    var retainedStateCount: Int {
        return scope?.policy.sync { count + results.count + (completion == nil ? 0 : 1) } ?? 0
    }

    deinit {
        end()
    }
}
