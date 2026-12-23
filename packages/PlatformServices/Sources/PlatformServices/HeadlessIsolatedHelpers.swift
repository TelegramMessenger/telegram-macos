import Foundation

public final class HeadlessIsolatedHelpers: IsolatedBackend {
    public enum Answer {
        case reply(Data)
        case message(IsolatedMessage)
        case unchecked(Data)
        case uncheckedMessage(IsolatedMessage)
        case failure(IsolatedFailureCode)
        case bytes(Data)
        case attached(Data, IsolatedAttachments)
        case crash
        case blamedCrash
    }

    public typealias Handler = (_ request: IsolatedHelperRequest, _ answer: @escaping (Answer) -> Void) -> Void

    private let lock = NSLock()
    private var handlers: [String: Handler] = [:]
    private var launches: [String: Int] = [:]
    private var payloads: [String: [Data]] = [:]
    private let honorsCancellation: Bool
    public let carriesAttachments: Bool

    public init(honorsCancellation: Bool = true, carriesAttachments: Bool = true) {
        self.honorsCancellation = honorsCancellation
        self.carriesAttachments = carriesAttachments
    }

    public static func service(_ helper: IsolatedHelper, work: @escaping IsolatedHelperHost.Work) -> IsolatedService {
        service(helper, messageWork: { request, isCancelled in work(request, isCancelled).map { IsolatedMessage($0) } })
    }

    public static func service(_ helper: IsolatedHelper, messageWork work: @escaping IsolatedHelperHost.MessageWork) -> IsolatedService {
        let helpers = HeadlessIsolatedHelpers()
        helpers.handle(helper.name) { request, answer in
            DispatchQueue.global(qos: .userInitiated).async {
                switch work(request, { false }) {
                case let .success(message): answer(.message(message))
                case let .failure(code): answer(.failure(code))
                }
            }
        }
        return IsolatedTransport(helper: helper, backend: helpers)
    }

    public func handle(_ name: String, _ handler: Handler?) { lock.withLock { handlers[name] = handler } }
    public func launchCount(of name: String) -> Int { lock.withLock { launches[name] ?? 0 } }
    public func receivedPayloads(of name: String) -> [Data] { lock.withLock { payloads[name] ?? [] } }

    public func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        let handler = try lock.withLock { () throws -> Handler in
            guard let handler = handlers[helper.name] else { throw IsolatedServiceError.unavailable }
            launches[helper.name, default: 0] += 1
            return handler
        }
        return HeadlessIsolatedConnection(helper: helper, honorsCancellation: honorsCancellation, events: events) { [weak self] request, answer in
            self?.record(request.payload, of: helper.name)
            handler(request, answer)
        }
    }

    private func record(_ payload: Data, of name: String) { lock.withLock { payloads[name, default: []].append(payload) } }
}

private final class HeadlessIsolatedConnection: IsolatedConnection {
    private let queue = DispatchQueue(label: "org.telegram.HeadlessIsolatedConnection")
    private let handler: HeadlessIsolatedHelpers.Handler
    private let honorsCancellation: Bool
    private var session: IsolatedHelperSession
    private var events: ((IsolatedConnectionEvent) -> Void)?

    init(helper: IsolatedHelper, honorsCancellation: Bool, events: @escaping (IsolatedConnectionEvent) -> Void,
         handler: @escaping HeadlessIsolatedHelpers.Handler) {
        session = IsolatedHelperSession(helper: helper)
        self.honorsCancellation = honorsCancellation
        self.events = events
        self.handler = handler
    }

    func send(_ frame: Data) { send(frame, attachments: IsolatedAttachments()) }
    func send(_ frame: Data, attachments: IsolatedAttachments) { queue.async { self.receive(frame, attachments) } }
    func terminate() { queue.async { self.events = nil } }

    private func receive(_ frame: Data, _ attachments: IsolatedAttachments) {
        guard events != nil else { return }
        guard let received = try? session.receive(frame, attachments: attachments) else { return close() }
        for event in received {
            switch event {
            case .start: emit(session.ready())
            case let .request(request): handler(request) { answer in self.queue.async { self.deliver(answer, to: request.id) } }
            case let .cancel(id): if honorsCancellation { emit(session.fail(.cancelled, to: id)) }
            case let .respond(message): emit(message)
            }
        }
    }

    private func deliver(_ answer: HeadlessIsolatedHelpers.Answer, to id: UInt64) {
        switch answer {
        case let .reply(payload): emit(session.reply(IsolatedMessage(payload), to: id))
        case let .message(message): emit(session.reply(message, to: id))
        case let .unchecked(payload): emit(session.uncheckedReply(IsolatedMessage(payload), to: id))
        case let .uncheckedMessage(message): emit(session.uncheckedReply(message, to: id))
        case let .failure(code): emit(session.fail(code, to: id))
        case let .bytes(bytes): emit(IsolatedMessage(bytes))
        case let .attached(bytes, attachments): emit(IsolatedMessage(bytes, attachments: attachments))
        case .crash: close()
        case .blamedCrash: close(.crashed([id]))
        }
    }

    private func emit(_ message: IsolatedMessage?) {
        guard let message else { return }
        events?(message.attachments.isEmpty ? .received(message.data) : .attached(message.data, message.attachments))
    }

    private func close(_ event: IsolatedConnectionEvent = .closed) {
        let events = self.events
        self.events = nil
        events?(event)
    }
}
