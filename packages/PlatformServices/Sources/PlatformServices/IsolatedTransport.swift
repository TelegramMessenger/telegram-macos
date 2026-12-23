import Foundation

public enum IsolatedConnectionEvent {
    case received(Data)
    case attached(Data, IsolatedAttachments)
    case crashed([UInt64])
    case closed
}

public protocol IsolatedConnection: AnyObject {
    func send(_ frame: Data)
    func send(_ frame: Data, attachments: IsolatedAttachments)
    func terminate()
}

public extension IsolatedConnection {
    func send(_ frame: Data, attachments: IsolatedAttachments) { attachments.isEmpty ? send(frame) : terminate() }
}

public protocol IsolatedBackend: AnyObject {
    var carriesAttachments: Bool { get }
    func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection
}

public extension IsolatedBackend {
    var carriesAttachments: Bool { false }
}

public final class IsolatedTransport: IsolatedService {
    public typealias Completion = (Result<IsolatedMessage, IsolatedServiceError>) -> Void

    private let helper: IsolatedHelper
    private let backend: IsolatedBackend
    private let callbackQueue: DispatchQueue
    private let connectionQueue = DispatchQueue(label: "org.telegram.IsolatedTransport", qos: .userInitiated)
    private let lock = NSLock()
    private var session: IsolatedSession
    private var completions: [UInt64: Completion] = [:]
    private var losses: [UInt64: () -> Void] = [:]
    private var wake: (time: TimeInterval, item: DispatchWorkItem)?
    private var connection: (generation: UInt64, link: IsolatedConnection)?

    public init(helper: IsolatedHelper, backend: IsolatedBackend, limits: IsolatedLimits? = nil,
                callbackQueue: DispatchQueue? = nil) {
        self.helper = helper
        self.backend = backend
        self.callbackQueue = callbackQueue ?? (helper.completesInOrder
            ? DispatchQueue(label: "org.telegram.IsolatedTransport.completions", qos: .userInitiated) : .global(qos: .userInitiated))
        session = IsolatedSession(limits: limits ?? helper.limits, concurrency: helper.maximumConcurrentRequests)
    }

    deinit {
        wake?.item.cancel()
        session.invalidate()
        deliver(session.takeEffects())
        connection?.link.terminate()
    }

    var usage: (requests: Int, bytes: Int) { lock.withLock { session.usage } }

    @discardableResult
    public func submit(_ operation: IsolatedOperationID, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority,
                       completion: @escaping Completion) -> IsolatedRequestHandle {
        var message = message
        if message.data.startIndex != 0 { message.data = message.data.subdata(in: message.data.startIndex..<message.data.endIndex) }
        let known = helper.operations[operation]
        let isCarried = known?.needsAttachments != true || backend.carriesAttachments
        let isValid = known?.accepts(request: message) ?? false
        let id = update { session, now -> UInt64 in
            let id: UInt64
            if !isCarried {
                id = session.refuse(.unavailable)
            } else if let known, isValid {
                id = session.submit(known, message: message, timeout: timeout, priority: priority, now: now)
            } else {
                id = session.refuse(known == nil ? .unsupportedOperation : .invalidRequest)
            }
            completions[id] = completion
            return id
        }
        return IsolatedRequestHandle(id: id) { [weak self] onlyWaiting in
            self?.update { $0.cancel(id, onlyWaiting: onlyWaiting, now: $1) }
        }
    }

    public func lease(onLoss: @escaping () -> Void) -> IsolatedLease {
        let id = update { session, now -> UInt64 in
            let id = session.lease(now: now)
            losses[id] = onLoss
            return id
        }
        return IsolatedLease { [weak self] in
            _ = self?.update { session, now -> (() -> Void)? in
                session.release(id, now: now)
                return self?.losses.removeValue(forKey: id)
            }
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
        for effect in effects {
            switch effect {
            case let .complete(id, result):
                if let completion = completions.removeValue(forKey: id) { callbackQueue.async { completion(result) } }
            case let .lost(lease):
                if let onLoss = losses.removeValue(forKey: lease) { callbackQueue.async(execute: onLoss) }
            case .launch, .send, .terminate: continue
            }
        }
    }

    private func scheduleWake() {
        guard let time = session.nextWake, time < wake?.time ?? .infinity else { return }
        wake?.item.cancel()
        let item = DispatchWorkItem { [weak self] in self?.wakeUp() }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + max(0, time - ProcessInfo.processInfo.systemUptime), execute: item)
        wake = (time, item)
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
                if let connection, connection.generation == generation { connection.link.send(frame.data, attachments: frame.attachments) }
            case let .terminate(generation):
                guard let connection, connection.generation == generation else { continue }
                self.connection = nil
                connection.link.terminate()
            case .complete, .lost: continue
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
        case let .crashed(culprits):
            update { $0.disconnect(generation: generation, culprits: Set(culprits), now: $1) }
        case let .received(bytes): receive(IsolatedMessage(bytes), generation)
        case let .attached(bytes, attachments): receive(IsolatedMessage(bytes, attachments: attachments), generation)
        }
    }

    private func receive(_ message: IsolatedMessage, _ generation: UInt64) {
        update { $0.receive(message, generation: generation, now: $1) }
        while let candidate = update({ $0.nextCandidate(generation: generation, now: $1) }) {
            let isValid = candidate.operation.accepts(reply: candidate.reply, to: candidate.request)
            update { $0.settle(candidate, isValid: isValid, now: $1) }
        }
    }
}
