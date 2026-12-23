import Foundation
import PlatformServices
import WidgetEngineContract
import WidgetEngineCore
import XCTest

final class ScriptedEngine: WidgetHelperEngine {
    enum Backend: String { case nova, native }

    let features: Set<String>
    let outbox: WidgetCallbackOutbox
    private let thread = DispatchQueue(label: "engine")
    private let script: (ScriptedEngine, String) -> Void
    private let lock = NSLock()
    private var events: [String] = []
    private var started: (html: String, configuration: WidgetEngineConfiguration)?

    init(features: Set<String>, outbox: WidgetCallbackOutbox, script: @escaping (ScriptedEngine, String) -> Void) {
        self.features = features
        self.outbox = outbox
        self.script = script
    }

    var log: [String] { lock.withLock { events } }
    var html: String? { lock.withLock { started?.html } }
    var configuration: WidgetEngineConfiguration? { lock.withLock { started?.configuration } }

    func note(_ event: String) { lock.withLock { events.append(event) } }

    func apply(_ message: WidgetEngineMessage<WidgetEngineConfiguration>) {
        switch message {
        case let .start(html, configuration):
            lock.withLock { started = (html, configuration) }
            thread.async { [self] in script(self, html) }
        case let .event(json): note("event \(json)")
        case let .activationEvent(json, gesture): note("\(json) \(gesture)")
        case let .answer(id, answered, result, failure): note("answer \(id) \(answered) \(result ?? "-") \(failure ?? "-")")
        default: note("other")
        }
    }

    func perform(_ call: WidgetEngineCall, id: Int) {
        thread.async { [self] in
            switch call {
            case let .morph(html): outbox.emit(.morphed(call: id, html == "<b>"))
            case let .evaluate(code): outbox.emit(.evaluated(call: id, code))
            }
        }
    }

    func close() {
        note("close")
        thread.async { [self] in outbox.emit(.died("terminated")) }
    }
}

final class ScriptedValidator: WidgetValidatorRunner {
    let nodeCount = 3
    let stopped: String? = nil
    private let theme: String
    private let onBatch: () -> Void

    private let onClose: () -> Void

    init(theme: String, onBatch: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.theme = theme
        self.onBatch = onBatch
        self.onClose = onClose
    }

    func begin() {}
    func close() { onClose() }
    func apply(_ request: WidgetValidatorRequest) {}
    func answer(_ request: WidgetValidatorRequest) -> WidgetValidatorReply? {
        onBatch()
        let padding = String(repeating: " ", count: Int(request.text ?? "") ?? 0)
        return WidgetValidatorReply(text: "\(theme) \(request.words?.count ?? 0)" + padding)
    }
}

final class WidgetHelperLab {
    typealias Core = WidgetHelperCore<ScriptedEngine, ScriptedValidator>

    static let engine = WidgetRole.engine(features: "", backend: "nova")
    static let validator = WidgetRole.validator(theme: "dark", shared: true, icons: false)

    static func unchecked(timeLimit: TimeInterval = 30, concurrency: Int = 8) -> IsolatedHelper {
        IsolatedHelper(name: IsolatedHelper.widgetEngine.name, operations: [.widgetSend, .widgetEvents, .widgetValidate].map {
            IsolatedOperation(id: $0, maximumRequestBytes: 64 << 20, maximumReplyBytes: 64 << 20, timeLimit: timeLimit,
                              validateRequest: { _ in true }, validateReply: { _, _ in true })
        }, maximumConcurrentRequests: concurrency, completesInOrder: true)
    }

    let service: IsolatedService
    let client: WidgetIsolatedClient
    private let helpers = HeadlessIsolatedHelpers()
    private let state = State()

    private final class State {
        let lock = NSLock()
        var cores: [Core] = []
        var engines: [ScriptedEngine] = []
        var heard: [Int: [WidgetEngineCallback]] = [:]
        var opened = 0
        var forged: [IsolatedOperationID: (_ session: Int) -> Data] = [:]
        var received: [IsolatedOperationID] = []
        var waiting: ((HeadlessIsolatedHelpers.Answer) -> Void)?
    }

    init(sandboxed: Bool = true, validatorBackend: String = "nova", helper: IsolatedHelper = .widgetEngine, limits: IsolatedLimits? = nil,
         script: @escaping (ScriptedEngine, String) -> Void = { engine, _ in engine.outbox.emit(.signal(.loaded)) }, onBatch: @escaping () -> Void = {},
         onValidatorClose: @escaping () -> Void = {}) {
        let service = IsolatedTransport(helper: helper, backend: helpers, limits: limits)
        self.service = service
        client = WidgetIsolatedClient { service }
        let makeCore = { [state] in
            Core(sandboxed: sandboxed, requiredBackend: "nova", validatorBackend: { validatorBackend }, makeEngine: { features, _, outbox in
                let engine = ScriptedEngine(features: features, outbox: outbox, script: script)
                state.lock.withLock { state.engines.append(engine) }
                return engine
            }, makeValidator: { theme, _, _, _ in ScriptedValidator(theme: theme, onBatch: onBatch, onClose: onValidatorClose) })
        }
        helpers.handle(helper.name) { [state, weak helpers] request, answer in
            guard let launch = helpers?.launchCount(of: helper.name) else { return }
            let (core, forged) = state.lock.withLock { () -> (Core, Data?) in
                while state.cores.count < launch { state.cores.append(makeCore()) }
                state.received.append(request.operation)
                if request.operation == .widgetEvents { state.waiting = answer }
                if case let (session, .open)? = WidgetIsolatedPayload.input(request.payload) { state.opened = session }
                return (state.cores[launch - 1], state.forged.removeValue(forKey: request.operation)?(state.opened))
            }
            if let forged { return answer(.unchecked(forged)) }
            DispatchQueue(label: "helper").async {
                switch core.answer(request) {
                case let .success(reply): answer(.reply(reply))
                case let .failure(code): answer(.failure(code))
                }
            }
        }
    }

    var launches: Int { helpers.launchCount(of: IsolatedHelper.widgetEngine.name) }
    var engines: [ScriptedEngine] { state.lock.withLock { state.engines } }

    func received(_ operation: IsolatedOperationID) -> Int { state.lock.withLock { state.received.filter { $0 == operation }.count } }

    func forge(_ operation: IsolatedOperationID, _ reply: @escaping (_ session: Int) -> Data) { state.lock.withLock { state.forged[operation] = reply } }

    func forge(_ callbacks: [WidgetEngineCallback], for sessions: [Int]? = nil) {
        forge(.widgetEvents) { opened in WidgetIsolatedPayload.encode((sessions ?? [opened]).map { ($0, 1, callbacks.map(\.record)) }) }
    }

    func crash() { answerWaitingRequest(.crash) }

    func answerWaitingRequest(_ answer: HeadlessIsolatedHelpers.Answer) { state.lock.withLock { state.waiting }?(answer) }

    func callbacks(_ session: Int) -> [WidgetEngineCallback] { state.lock.withLock { state.heard[session] ?? [] } }

    func open(_ role: WidgetRole = WidgetHelperLab.engine, onCallback: @escaping (Int, WidgetEngineCallback) -> Void = { _, _ in }) -> Int {
        client.open(role) { [state] session, callback in
            state.lock.withLock { state.heard[session, default: []].append(callback) }
            onCallback(session, callback)
        }
    }

    func start(_ html: String = "", in session: Int, _ configuration: WidgetEngineConfiguration = .small) {
        client.send(.message(.start(html: html, config: configuration)), to: session)
    }

    func submit(_ operation: IsolatedOperationID, _ payload: Data) -> Result<Data, IsolatedServiceError> {
        Result { try service.submitAndWait(operation, payload: payload, timeout: 5) }.mapError { $0 as? IsolatedServiceError ?? .unavailable }
    }
}

extension WidgetEngineConfiguration {
    static let small = WidgetEngineConfiguration(width: 320, height: 200, scale: 2, theme: "light")

    func with(_ change: (inout Self) -> Void) -> Self {
        var copy = self
        change(&copy)
        return copy
    }
}

func waitUntil(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 20)
    while !condition(), Date() < deadline { Thread.sleep(forTimeInterval: 0.002) }
    XCTAssertTrue(condition(), file: file, line: line)
}

func operations(_ count: Int, words: Int) -> Data {
    var bytes = Data([0x31, 0x4f, 0x57, 0x54])
    for shift in stride(from: 0, to: 32, by: 8) { bytes.append(UInt8(truncatingIfNeeded: count >> shift)) }
    return bytes + Data(count: words * 4)
}
