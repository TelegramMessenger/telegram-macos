import Foundation

public enum IsolatedConnectionEvent {
    case received(Data)
    case closed
}

public protocol IsolatedConnection: AnyObject {
    func send(_ frame: Data)
    func terminate()
}

public protocol IsolatedBackend: AnyObject {
    func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection
}

public final class IsolatedTransport: IsolatedService {
    public typealias Completion = (Result<Data, IsolatedServiceError>) -> Void

    private let helper: IsolatedHelper
    private let backend: IsolatedBackend
    private let callbackQueue: DispatchQueue
    private let connectionQueue = DispatchQueue(label: "org.telegram.IsolatedTransport", qos: .userInitiated)
    private let lock = NSLock()
    private var session: IsolatedSession
    private var completions: [UInt64: Completion] = [:]
    private var wake: (time: TimeInterval, item: DispatchWorkItem)?
    private var connection: (generation: UInt64, link: IsolatedConnection)?

    public init(helper: IsolatedHelper, backend: IsolatedBackend, limits: IsolatedLimits = IsolatedLimits(),
                callbackQueue: DispatchQueue = .global(qos: .userInitiated)) {
        self.helper = helper
        self.backend = backend
        self.callbackQueue = callbackQueue
        session = IsolatedSession(limits: limits, concurrency: helper.maximumConcurrentRequests)
    }

    deinit {
        wake?.item.cancel()
        session.invalidate()
        deliver(session.takeEffects())
        connection?.link.terminate()
    }

    var usage: (requests: Int, bytes: Int) { lock.withLock { session.usage } }

    @discardableResult
    public func submit(_ operation: IsolatedOperationID, payload: Data, timeout: TimeInterval, priority: IsolatedRequestPriority,
                       completion: @escaping Completion) -> IsolatedRequestHandle {
        let payload = payload.startIndex == 0 ? payload : payload.subdata(in: payload.startIndex..<payload.endIndex)
        let known = helper.operations[operation]
        let isValid = known?.accepts(request: payload) ?? false
        let id = update { session, now -> UInt64 in
            let id: UInt64
            if let known, isValid {
                id = session.submit(known, payload: payload, timeout: timeout, priority: priority, now: now)
            } else {
                id = session.refuse(known == nil ? .unsupportedOperation : .invalidRequest)
            }
            completions[id] = completion
            return id
        }
        return IsolatedRequestHandle(id: id) { [weak self] in
            self?.update { $0.cancel(id, now: $1) }
        }
    }

    private func update<T>(_ change: (inout IsolatedSession, TimeInterval) -> T) -> T {
        lock.withLock {
            let result = change(&session, ProcessInfo.processInfo.systemUptime)
            let effects = session.takeEffects()
            deliver(effects)
            if !effects.isEmpty { connectionQueue.async { self.perform(effects) } }
            scheduleWake()
            return result
        }
    }

    private func deliver(_ effects: [IsolatedSession.Effect]) {
        for case let .complete(id, result) in effects {
            guard let completion = completions.removeValue(forKey: id) else { continue }
            callbackQueue.async { completion(result) }
        }
    }

    private func scheduleWake() {
        let time = session.nextWake
        guard wake?.time != time else { return }
        wake?.item.cancel()
        wake = time.map { time in
            let item = DispatchWorkItem { [weak self] in self?.wakeUp() }
            let delay = max(0, time - ProcessInfo.processInfo.systemUptime)
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay, execute: item)
            return (time, item)
        }
    }

    private func wakeUp() {
        update { session, now in
            wake = nil
            session.tick(now: now)
        }
    }

    private func perform(_ effects: [IsolatedSession.Effect]) {
        for effect in effects {
            switch effect {
            case let .launch(generation): launch(generation)
            case let .send(frame, generation):
                if let connection, connection.generation == generation { connection.link.send(frame) }
            case let .terminate(generation):
                guard let connection, connection.generation == generation else { continue }
                self.connection = nil
                connection.link.terminate()
            case .complete: continue
            }
        }
    }

    private func launch(_ generation: UInt64) {
        do {
            connection = (generation, try backend.launch(helper) { [weak self] event in self?.handle(event, generation) })
        } catch {
            update { $0.disconnect(generation: generation, now: $1) }
        }
    }

    private func handle(_ event: IsolatedConnectionEvent, _ generation: UInt64) {
        switch event {
        case .closed:
            update { $0.disconnect(generation: generation, now: $1) }
        case let .received(bytes):
            update { $0.receive(bytes, generation: generation, now: $1) }
            while let candidate = update({ $0.nextCandidate(generation: generation, now: $1) }) {
                let isValid = candidate.operation.accepts(reply: candidate.reply, to: candidate.request)
                update { $0.settle(candidate, isValid: isValid, now: $1) }
            }
        }
    }
}
