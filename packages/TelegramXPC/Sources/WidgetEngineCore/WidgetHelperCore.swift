import Foundation
import PlatformServices
import WidgetEngineContract

package protocol WidgetHelperEngine: WidgetEngineRunner where Config == WidgetEngineConfiguration {
    associatedtype Backend: RawRepresentable where Backend.RawValue == String
    func perform(_ call: WidgetEngineCall, id: Int)
}

package final class WidgetHelperCore<Engine: WidgetHelperEngine, Validator: WidgetValidatorRunner> {
    package typealias MakeEngine = (Set<String>, Engine.Backend, WidgetCallbackOutbox) -> Engine
    package typealias MakeValidator = (_ theme: String, _ shared: Bool, _ icons: Bool, WidgetValidatorCore<Validator>) -> Validator

    private enum Role {
        case engine(WidgetEngineCore<Engine>)
        case validator(WidgetValidatorCore<Validator>)
    }

    private struct Session {
        let client: Int
        let role: Role
        let outbox: WidgetCallbackOutbox
    }

    private let isSandboxed: Bool
    private let requiredBackend: String?
    private let validatorBackend: () -> String
    private let makeEngine: MakeEngine
    private let makeValidator: MakeValidator
    private let condition = WidgetHelperCondition()
    private var sessions: [Int: Session] = [:]
    private var waiting = 0

    package init(sandboxed: Bool, requiredBackend: String?, validatorBackend: @escaping () -> String, makeEngine: @escaping MakeEngine,
                 makeValidator: @escaping MakeValidator) {
        isSandboxed = sandboxed
        self.requiredBackend = requiredBackend
        self.validatorBackend = validatorBackend
        self.makeEngine = makeEngine
        self.makeValidator = makeValidator
    }

    package func answer(_ request: IsolatedHelperRequest) -> Result<Data, IsolatedFailureCode> {
        switch request.operation {
        case .widgetSend:
            guard let (id, input) = WidgetIsolatedPayload.input(request.payload), apply(input, to: id) else { break }
            return .success(Data())
        case .widgetEvents:
            guard let client = WidgetIsolatedPayload.client(request.payload) else { break }
            return .success(WidgetIsolatedPayload.encode(callbacks(of: client, within: request.timeLimit / 2)))
        case .widgetValidate:
            guard let (id, _) = WidgetIsolatedPayload.validatorRequest(request.payload), case let .validator(core)? = session(id)?.role else { break }
            return .success(IsolatedWriter.payload([id, core.call(request.payload.dropFirst(8))]))
        default: break
        }
        return .failure(.malformedInput)
    }

    private func apply(_ input: WidgetEngineInput, to id: Int) -> Bool {
        switch input {
        case let .open(.engine(features, backend), client):
            let core = WidgetEngineCore<Engine>(sandboxed: isSandboxed, requiredBackend: requiredBackend)
            return open(id, .engine(core), for: client) { outbox in
                core.open(features: features, backend: backend) { makeEngine($0, $1, outbox) }
            }
        case let .open(.validator(theme, shared, icons), client):
            let core = WidgetValidatorCore<Validator>()
            return open(id, .validator(core), for: client) { _ in
                guard isSandboxed else { return "the widget validator service is not sandboxed" }
                if let requiredBackend, validatorBackend() != requiredBackend { return "the widget validator service runs only \(requiredBackend)" }
                return core.open { makeValidator(theme, shared, icons, core) }
            }
        case .close:
            close(id)
        case .message, .call, .answer:
            guard let session = session(id), case let .engine(core) = session.role else { return false }
            if case let .message(message) = input { core.send(message) }
            if case let .call(call, kind) = input { core.engine(for: kind)?.perform(kind, id: call) }
            if case let .answer(query, json) = input { session.outbox.answer(query, json) }
        }
        return true
    }

    private func session(_ id: Int) -> Session? { condition.withLock { sessions[id] } }

    private func open(_ id: Int, _ role: Role, for client: Int, start: (WidgetCallbackOutbox) -> String?) -> Bool {
        let outbox = WidgetCallbackOutbox(condition)
        let isFree = condition.withLock { () -> Bool in
            guard sessions[id] == nil, sessions.count < WidgetEngineLimits.sessions else { return false }
            sessions[id] = Session(client: client, role: role, outbox: outbox)
            return true
        }
        if isFree, let refusal = start(outbox) { outbox.emit(.died(refusal)) }
        return isFree
    }

    private func close(_ id: Int) {
        guard let session = condition.withLock({ sessions.removeValue(forKey: id) }) else { return }
        session.outbox.close()
        switch session.role {
        case let .engine(core): core.close()
        case let .validator(core): core.close()
        }
    }

    private func callbacks(of client: Int, within time: TimeInterval) -> [(session: Int, first: Int, records: [Data])] {
        let deadline = DispatchTime.now() + time
        return condition.withLock {
            waiting += 1
            defer { waiting -= 1 }
            while true {
                let own = sessions.filter { $0.value.client == client }
                var batches: [(session: Int, first: Int, records: [Data])] = [], room = WidgetEngineLimits.callbacks - (16 << 10)
                for (id, session) in own {
                    if let (first, records) = session.outbox.take(&room) { batches.append((id, first, records)) }
                }
                guard batches.isEmpty, !own.isEmpty, waiting <= WidgetEngineLimits.waitingRequests, condition.wait(until: deadline) else { return batches }
            }
        }
    }
}
