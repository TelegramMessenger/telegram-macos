import Foundation
import TelegramCore

enum AnalyticsCommon {
    static func params() -> [String: JSON] {
        let info = Bundle.main.infoDictionary ?? [:]
        return [
            "platform": .string(AnalyticsValues.Platform.macos.rawValue),
            "schema_version": .number(Double(AnalyticsSchema.version)),
            "app_version": .string(info["CFBundleShortVersionString"] as? String ?? ""),
            "build": .string(info["CFBundleVersion"] as? String ?? ""),
        ]
    }
}

private final class AnalyticsFlowOwner {}

public final class AnalyticsFlow<Spec: AnalyticsFlowSpec>: AnalyticsRevocable {
    public typealias Sink = (_ type: String, _ data: JSON) -> Void
    public static var maxSteps: Int { 50 }

    private var sink: Sink?
    private let scope: AnalyticsScope?
    private let clock: () -> TimeInterval
    private var startTime: TimeInterval
    private var lastElapsedMs = 0
    private var params: [Spec.Param: JSON] = [:]
    private var steps: [(Spec.Step, Int)] = []
    private var stepCount = 0
    private var lastStep: String?
    private var isFinished = false
    private var source: String?

    private init(scope: AnalyticsScope?, sink: @escaping Sink, clock: @escaping () -> TimeInterval, source: String?) {
        let scope = AnalyticsValidationSpec.flows[Spec.id] == nil ? nil : scope
        self.scope = scope
        self.sink = scope == nil ? nil : sink
        self.clock = clock
        self.startTime = scope?.perform { clock() } ?? 0
        self.source = scope == nil ? nil : source
        if let scope = scope {
            if startTime.isFinite {
                scope.observe(self)
            } else {
                revokeAnalytics()
            }
        } else {
            revokeAnalytics()
        }
    }

    convenience init(sink: @escaping Sink, clock: @escaping () -> TimeInterval, source: String? = nil) {
        let policy = AnalyticsCollectionPolicy()
        let owner = AnalyticsFlowOwner()
        policy.setOwner(owner)
        policy.isEnabled = true
        self.init(scope: policy.makeScope(owner: owner, privacy: .ordinary), sink: sink, clock: clock, source: source)
    }

    public convenience init(engine: TelegramEngine, scope: AnalyticsScope? = nil) {
        let analytics = Analytics.shared
        let eligibleScope = analytics.policy.sync {
            analytics.policy.accepts(scope, owner: engine.account) ? scope : nil
        }
        self.init(analytics: analytics, scope: eligibleScope)
    }

    public convenience init(analytics: Analytics, scope: AnalyticsScope? = nil, source: AnalyticsScreen? = nil) {
        let eligibleScope = analytics.policy.sync {
            analytics.policy.accepts(scope) && source?.isAnalyticsExcluded != true ? scope : nil
        }
        self.init(scope: eligibleScope, sink: { [weak analytics] type, data in
            analytics?.sendRaw(type: type, data: data, scope: eligibleScope)
        }, clock: { [weak analytics] in
            analytics?.now ?? ProcessInfo.processInfo.systemUptime
        }, source: source?.rawValue)
    }

    public func setValue(_ key: Spec.Param, _ value: @autoclosure () -> JSON?) {
        scope?.perform {
            guard !isFinished else { return }
            let value = value()
            guard !isFinished, scope?.isValid == true else { return }
            guard !isExcludedValue(key, value), AnalyticsValidation.acceptsFlowValue(flow: Spec.id, key: key.rawValue, value: value) else {
                revokeAnalytics()
                scope?.removeObserver(self)
                return
            }
            params[key] = value
        }
    }

    public func setValueIfAbsent(_ key: Spec.Param, _ value: @autoclosure () -> JSON) {
        scope?.perform {
            guard !isFinished, params[key] == nil else { return }
            let value = value()
            guard !isFinished, scope?.isValid == true else { return }
            guard !isExcludedValue(key, value), AnalyticsValidation.acceptsFlowValue(flow: Spec.id, key: key.rawValue, value: value) else {
                revokeAnalytics()
                scope?.removeObserver(self)
                return
            }
            if params[key] == nil {
                params[key] = value
            }
        }
    }

    public func step(_ step: Spec.Step) {
        scope?.perform {
            guard !isFinished, step.rawValue != lastStep else { return }
            guard AnalyticsValidationSpec.flows[Spec.id]?.steps.contains(step.rawValue) == true, let elapsed = elapsedMs() else {
                revokeAnalytics()
                scope?.removeObserver(self)
                return
            }
            guard !isFinished, scope?.isValid == true else { return }
            lastStep = step.rawValue
            stepCount = min(AnalyticsValidation.maximumInteger, stepCount + 1)
            if steps.count < Self.maxSteps {
                steps.append((step, elapsed))
            }
        }
    }

    public func finish(_ outcome: AnalyticsFlowOutcome) {
        scope?.perform {
            guard !isFinished, let sink = sink else { return }
            isFinished = true
            guard let elapsed = elapsedMs() else {
                revokeAnalytics()
                scope?.removeObserver(self)
                return
            }
            var data = AnalyticsCommon.params()
            for (key, value) in params {
                data[key.rawValue] = value
            }
            data["flow"] = .string(Spec.id)
            data["outcome"] = .string(outcome.rawValue)
            data["steps"] = .array(steps.map { .array([.string($0.0.rawValue), .number(Double($0.1))]) })
            data["step_count"] = .number(Double(stepCount))
            data["duration_ms"] = .number(Double(elapsed))
            guard scope?.isValid == true else { return }
            if let source = source {
                data["source"] = .string(source)
            }
            revokeAnalytics()
            scope?.removeObserver(self)
            guard AnalyticsValidation.validate(type: AnalyticsEventName.flowEnd.rawValue, params: data).isEmpty else { return }
            sink(AnalyticsEventName.flowEnd.rawValue, .dictionary(data))
        }
    }

    func revokeAnalytics() {
        isFinished = true
        sink = nil
        params.removeAll()
        steps.removeAll()
        stepCount = 0
        lastStep = nil
        startTime = 0
        lastElapsedMs = 0
        source = nil
    }

    public func discard() {
        scope?.policy.sync {
            revokeAnalytics()
            scope?.removeObserver(self)
        }
    }

    var recordedStepCount: Int {
        return scope?.policy.sync { stepCount } ?? 0
    }

    var storedStepCount: Int {
        return scope?.policy.sync { steps.count } ?? 0
    }

    private func isExcludedValue(_ key: Spec.Param, _ value: JSON?) -> Bool {
        return key.rawValue == "peer_type" && value == .string(AnalyticsValues.PeerType.secretChat.rawValue)
    }

    private func elapsedMs() -> Int? {
        guard let elapsed = AnalyticsValidation.elapsedMilliseconds(since: startTime, now: clock()), scope?.isValid == true, sink != nil, elapsed >= lastElapsedMs else { return nil }
        lastElapsedMs = elapsed
        let resolution = AnalyticsValidationSpec.flows[Spec.id]?.resolution ?? 1
        return elapsed / resolution * resolution
    }

    deinit {
        finish(.abandoned)
    }
}

protocol AnalyticsFlowJourney: AnalyticsRevocable {
    associatedtype Spec: AnalyticsFlowSpec
    var scope: AnalyticsScope? { get }
    var flow: AnalyticsFlow<Spec>? { get set }
}

extension AnalyticsFlowJourney {
    static func eligibleScope(for context: AnalyticsContext, source: AnalyticsScreen? = nil) -> AnalyticsScope? {
        context.isExcluded || source?.isAnalyticsExcluded == true ? nil : context.scope
    }

    static func countBucket(_ count: Int) -> String {
        count == 1 ? "1" : count < 4 ? "2_3" : "4_plus"
    }

    func start(context: AnalyticsContext, source: AnalyticsScreen? = nil, prepare: (AnalyticsFlow<Spec>) -> Void, activate: (AnalyticsFlow<Spec>) -> Void) {
        scope?.perform {
            guard let analytics = context.analytics, !context.isExcluded else { return }
            let flow = AnalyticsFlow<Spec>(analytics: analytics, scope: scope, source: source)
            prepare(flow)
            guard scope?.isValid == true else { return }
            self.flow = flow
            scope?.observe(self)
            activate(flow)
        }
    }

    func finish(_ outcome: AnalyticsFlowOutcome) {
        let flow = self.flow
        self.flow = nil
        endObservation()
        flow?.finish(outcome)
    }

    func finish(step: Spec.Step, _ outcome: AnalyticsFlowOutcome = .fail, set: (AnalyticsFlow<Spec>) -> Void = { _ in }) {
        if let flow { set(flow) }
        flow?.step(step)
        finish(outcome)
    }

    func resetFlow() {
        flow?.discard()
        flow = nil
    }

    func endObservation() {
        scope?.policy.sync {
            revokeAnalytics()
            scope?.removeObserver(self)
        }
    }

    func discardIf(_ condition: () -> Bool) {
        scope?.policy.sync { if condition() { endObservation() } }
    }

    func restrictScope(to context: AnalyticsContext, when active: () -> Bool = { true }) {
        discardIf { active() && (context.isExcluded || context.scope !== scope) }
    }

    func retained(_ state: @autoclosure () -> [Bool], extra: @autoclosure () -> Int = 0) -> Int {
        scope?.policy.sync { (flow?.storedStepCount ?? 0) + extra() + state().filter { $0 }.count } ?? 0
    }
}

protocol AnalyticsStagedFlowJourney: AnalyticsFlowJourney {
    associatedtype Stage: Equatable
    var stage: Stage? { get set }
}

protocol AnalyticsRetryFlowJourney: AnalyticsStagedFlowJourney {
    var retryPending: Bool { get set }
    var retryCount: Int { get set }
}

extension AnalyticsRetryFlowJourney {
    func recordRetry(param: Spec.Param, step: Spec.Step) {
        retryPending = false
        retryCount = min(retryCount + 1, 4)
        flow?.setValue(param, .string(Self.countBucket(retryCount)))
        flow?.step(step)
    }

    func consumeRetry(param: Spec.Param, step: Spec.Step) {
        guard retryPending else { return }
        recordRetry(param: param, step: step)
    }

    func resetRetryFlow() {
        resetStagedFlow()
        retryPending = false
        retryCount = 0
    }
}

extension AnalyticsStagedFlowJourney {
    func resetStagedFlow() {
        resetFlow()
        stage = nil
    }

    func transition(from expected: Stage, to next: Stage, step: Spec.Step) {
        transition(when: { stage == expected }, to: next, step: step)
    }

    func transition(when valid: () -> Bool, to next: Stage, step: Spec.Step, set: (AnalyticsFlow<Spec>) -> Void = { _ in }) {
        scope?.perform {
            guard valid() else { return }
            stage = next
            if let flow { set(flow) }
            flow?.step(step)
        }
    }

    func step(when valid: () -> Bool, _ step: Spec.Step, set: (AnalyticsFlow<Spec>) -> Void = { _ in }) {
        scope?.perform {
            guard valid() else { return }
            if let flow { set(flow) }
            flow?.step(step)
        }
    }

    func step(in expected: Stage, _ step: Spec.Step) {
        scope?.perform { if stage == expected { flow?.step(step) } }
    }

    func finishStep(from expected: Stage, step: Spec.Step, outcome: AnalyticsFlowOutcome, set: (AnalyticsFlow<Spec>) -> Void = { _ in }) {
        finishStep(when: { stage == expected }, step: step, outcome: outcome, set: set)
    }

    func finishStep(when valid: () -> Bool, step: Spec.Step, outcome: AnalyticsFlowOutcome, set: (AnalyticsFlow<Spec>) -> Void = { _ in }) {
        scope?.perform {
            guard valid() else { return }
            finish(step: step, outcome, set: set)
        }
    }

    func finishResult<ResultValue: RawRepresentable>(from expected: Stage, param: Spec.Param, result: ResultValue, outcome: AnalyticsFlowOutcome) where ResultValue.RawValue == String {
        scope?.perform {
            guard stage == expected else { return }
            flow?.setValue(param, .string(result.rawValue))
            if let step = Spec.Step(rawValue: result.rawValue) { flow?.step(step) }
            finish(outcome)
        }
    }
}
