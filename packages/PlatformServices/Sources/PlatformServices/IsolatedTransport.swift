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
    func holdPriority(_ held: Bool)
    func terminate()
}

public extension IsolatedConnection {
    func send(_ frame: Data, attachments: IsolatedAttachments) { attachments.isEmpty ? send(frame) : terminate() }
    func holdPriority(_ held: Bool) {}
}

public protocol IsolatedBackend: AnyObject {
    var carriesAttachments: Bool { get }
    func has(_ helper: IsolatedHelper) -> Bool
    func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection
}

public extension IsolatedBackend {
    var carriesAttachments: Bool { false }
    func has(_ helper: IsolatedHelper) -> Bool { true }
}

public final class IsolatedTransport: IsolatedService {
    public typealias Completion = (Result<IsolatedMessage, IsolatedServiceError>) -> Void

    private enum Step {
        case perform([IsolatedSession.Effect]), holdPriority(Bool)
    }

    private static let wakeQueue = DispatchQueue(label: "org.telegram.IsolatedTransport.wake", qos: .userInitiated)
    private let helper: IsolatedHelper
    private let backend: IsolatedBackend
    private let callbackQueue: DispatchQueue
    private let connectionQueue = DispatchQueue(label: "org.telegram.IsolatedTransport", qos: .userInitiated)
    private let lock = NSLock()
    private var session: IsolatedSession
    private var requests: [UInt64: (completion: Completion, progress: IsolatedProgress?)] = [:]
    private var losses: [UInt64: () -> Void] = [:]
    private var finished: [Any] = []
    private var onMessage: ((IsolatedMessage) -> Bool)?
    private var wake: (time: TimeInterval, item: DispatchWorkItem)?
    private var steps: [Step] = []
    private var isStepping = false
    private var connection: (generation: UInt64, link: IsolatedConnection)?

    public init(helper: IsolatedHelper, backend: IsolatedBackend, limits: IsolatedLimits? = nil,
                callbackQueue: DispatchQueue? = nil) {
        self.helper = helper
        self.backend = backend
        self.callbackQueue = callbackQueue ?? (helper.completesInOrder
            ? DispatchQueue(label: "org.telegram.IsolatedTransport.completions", qos: .userInitiated) : .global(qos: .userInitiated))
        session = IsolatedSession(limits: limits ?? helper.limits, concurrency: helper.maximumConcurrentRequests, waiting: helper.maximumWaitingRequests, messages: helper.messages)
    }

    deinit {
        wake?.item.cancel()
        session.invalidate()
        _ = deliver(session.takeEffects())
        connection?.link.terminate()
    }

    var usage: (requests: Int, bytes: Int) { lock.withLock { session.usage } }
    public var isInstalled: Bool { backend.has(helper) }

    @discardableResult
    public func submit(_ operation: IsolatedOperationID, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority,
                       progress: ((Double) -> Void)?, completion: @escaping Completion) -> IsolatedRequestHandle {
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
            requests[id] = (completion, progress.map { IsolatedProgress(queue: callbackQueue, receive: $0) })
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
        return IsolatedLease(onPost: { [weak self] in self?.post($0, under: id) }, onGiveUp: { [weak self] in self?.update { $0.giveUp(under: id, now: $1) } }, onEnd: { [weak self] in
            _ = self?.update { session, now -> (() -> Void)? in
                session.release(id, now: now)
                return self?.losses.removeValue(forKey: id)
            }
        })
    }

    public func endIfIdle() { update { $0.endIfIdle(now: $1) } }

    private func post(_ message: IsolatedMessage, under lease: UInt64) {
        let isOwner = withLock { () -> Bool in
            let mayStep = !isStepping && session.isReady
            if mayStep { isStepping = true }
            change { $0.post(message, under: lease, now: $1) }
            return mayStep
        }
        if isOwner { step(isInline: true) }
    }

    public func receive(_ handler: @escaping (IsolatedMessage) -> Bool) { lock.withLock { onMessage = handler } }
    public func holdPriority(_ held: Bool) { lock.withLock { enqueue(.holdPriority(held)) } }

    private func update<T>(_ body: (inout IsolatedSession, TimeInterval) -> T) -> T { withLock { change(body) } }

    private func withLock<T>(_ body: () -> T) -> T {
        let (result, releasedAfterLock) = lock.withLock {
            defer { finished = [] }
            return (body(), finished)
        }
        return withExtendedLifetime(releasedAfterLock) { result }
    }

    @discardableResult
    private func change<T>(_ body: (inout IsolatedSession, TimeInterval) -> T) -> T {
        let now = PlatformClock.now
        let result = body(&session, now)
        var effects = session.takeEffects()
        if !deliver(effects) {
            session.refuseMessage(now: now)
            let ending = session.takeEffects()
            _ = deliver(ending)
            effects += ending
        }
        if effects.contains(where: \.isForConnection) { enqueue(.perform(effects)) }
        scheduleWake()
        return result
    }

    private func enqueue(_ step: Step) {
        steps.append(step)
        guard !isStepping else { return }
        isStepping = true
        connectionQueue.async { self.step(isInline: false) }
    }

    private func step(isInline: Bool) {
        var isFirst = true
        while true {
            let next = lock.withLock { () -> [Step] in
                isStepping = !steps.isEmpty
                guard !isStepping || !isInline || (isFirst && session.isReady) else {
                    connectionQueue.async { self.step(isInline: false) }
                    return []
                }
                defer { steps = [] }
                return steps
            }
            guard !next.isEmpty else { return }
            isFirst = false
            for step in next {
                switch step {
                case let .perform(effects): perform(effects)
                case let .holdPriority(held): connection?.link.holdPriority(held)
                }
            }
        }
    }

    private func deliver(_ effects: [IsolatedSession.Effect]) -> Bool {
        var isAccepted = true
        for effect in effects {
            switch effect {
            case let .message(message): isAccepted = isAccepted && onMessage?(message) == true
            case let .progress(id, fraction): requests[id]?.progress?.report(fraction)
            case let .complete(id, result):
                guard let request = requests.removeValue(forKey: id) else { continue }
                finished.append(request)
                request.progress?.end()
                callbackQueue.async { [completion = request.completion] in completion(result) }
            case let .lost(lease):
                guard let onLoss = losses.removeValue(forKey: lease) else { continue }
                finished.append(onLoss)
                callbackQueue.async(execute: onLoss)
            case .launch, .send, .terminate: continue
            }
        }
        return isAccepted
    }

    private func scheduleWake() {
        guard let time = session.nextWake, time < wake?.time ?? .infinity else { return }
        wake?.item.cancel()
        let item = DispatchWorkItem { [weak self] in self?.wakeUp() }
        Self.wakeQueue.asyncAfter(deadline: .now() + max(0, time - PlatformClock.now), execute: item)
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
            case .progress, .message, .complete, .lost: continue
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

private final class IsolatedProgress {
    private let lock = NSLock()
    private let queue: DispatchQueue
    private let receive: (Double) -> Void
    private var latest: Double?
    private var hasEnded = false

    init(queue: DispatchQueue, receive: @escaping (Double) -> Void) {
        self.queue = queue
        self.receive = receive
    }

    func end() { lock.withLock { hasEnded = true } }

    func report(_ fraction: Double) {
        let isScheduled = lock.withLock { () -> Bool in
            defer { latest = fraction }
            return latest != nil
        }
        guard !isScheduled else { return }
        queue.async { [self] in
            let fraction = lock.withLock { () -> Double? in
                defer { latest = nil }
                return hasEnded ? nil : latest
            }
            fraction.map(receive)
        }
    }
}
