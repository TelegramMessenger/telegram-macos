import Foundation

public enum IsolatedCrashOwner {
    public static var current: () -> UInt64 = { 0 }
    public static var adopt: (UInt64) -> Void = { _ in }
}

public final class IsolatedHelperHost {
    public typealias Work = (_ request: IsolatedHelperRequest, _ isCancelled: @escaping () -> Bool) -> Result<Data, IsolatedFailureCode>
    public typealias MessageWork = (_ request: IsolatedHelperRequest, _ isCancelled: @escaping () -> Bool) -> Result<IsolatedMessage, IsolatedFailureCode>

    static let watchdogMargin: TimeInterval = 1
    private let watchdog = DispatchQueue(label: "org.telegram.IsolatedHelper.watchdog", qos: .userInteractive)
    private let lock = NSLock()
    private let helper: IsolatedHelper
    private var session: IsolatedHelperSession
    private var cancelled: Set<UInt64> = []
    private var controls: [UInt64: IsolatedRequestControl] = [:]
    private var expiries: [UInt64: TimeInterval] = [:]
    private var nextCheck = TimeInterval.infinity
    private var idleWorkers: [DispatchQueue]
    private var waiting: [IsolatedHelperRequest] = []
    private let send: (IsolatedMessage) -> Void
    private let sendReply: (IsolatedFrame) -> Void
    private let exit: () -> Void
    private let work: MessageWork
    private let channels: IsolatedChannelHost?

    public convenience init(helper: IsolatedHelper, send: @escaping (Data) -> Void, exit: @escaping () -> Void, work: @escaping Work) {
        self.init(helper: helper, sendMessage: { send($0.data) }, exit: exit, messageWork: { request, isCancelled in work(request, isCancelled).map { IsolatedMessage($0) } })
    }

    public init(helper: IsolatedHelper, sendMessage send: @escaping (IsolatedMessage) -> Void, sendReply: ((_ head: [UInt8], _ payload: Data) -> Void)? = nil, exit: @escaping () -> Void,
                channels: IsolatedChannelHost? = nil, messageWork work: @escaping MessageWork) {
        self.helper = helper
        self.channels = channels
        session = IsolatedHelperSession(helper: helper)
        idleWorkers = (0..<helper.maximumConcurrentRequests).map { _ in DispatchQueue(label: "org.telegram.IsolatedHelper.work", qos: .userInitiated) }
        self.send = send
        self.sendReply = { frame in
            if let sendReply, frame.attachments.isEmpty { sendReply(frame.encodedHead, frame.payload) } else { send(frame.encodedMessage) }
        }
        self.exit = exit
        self.work = work
        channels?.attach { [weak self] message in
            guard let self else { return }
            self.lock.withLock { self.session.post(message) }.map(send)
        }
    }

    public func receive(_ bytes: Data) { receive(bytes, attachments: IsolatedAttachments()) }

    public func receive(_ bytes: Data, attachments: IsolatedAttachments) {
        let received = lock.withLock { () -> [IsolatedHelperSession.Event]? in
            guard let events = try? session.receive(bytes, attachments: attachments) else { return nil }
            for case let .cancel(id) in events { cancelled.insert(id) }
            for case let .request(request) in events { controls[request.id] = request.control }
            return events
        }
        guard let events = received else { return exit() }
        for event in events {
            switch event {
            case .start: lock.withLock { session.ready() }.map(send)
            case let .request(request):
                request.control.reporting { [weak self] fraction in
                    guard let self else { return }
                    self.lock.withLock { self.session.progress(fraction, of: request.id) }.map(self.send)
                }
                let worker = lock.withLock { () -> DispatchQueue? in
                    guard let worker = idleWorkers.popLast() else {
                        waiting.append(request)
                        return nil
                    }
                    return worker
                }
                if let worker { run(request, on: worker) }
            case let .cancel(id):
                lock.withLock { controls[id] }?.cancel()
                lock.withLock { () -> IsolatedMessage? in
                    guard let index = waiting.firstIndex(where: { $0.id == id }) else { return nil }
                    waiting.remove(at: index)
                    cancelled.remove(id)
                    controls[id] = nil
                    return session.fail(.cancelled, to: id)
                }.map(send)
            case let .respond(message): send(message)
            case let .message(message): if channels?.receive(message) != true { return exit() }
            }
        }
    }

    private func run(_ request: IsolatedHelperRequest, on worker: DispatchQueue) {
        lock.withLock {
            expiries[request.id] = ProcessInfo.processInfo.systemUptime + request.timeLimit + Self.watchdogMargin
            scheduleCheck()
        }
        worker.async { [self] in
            let isCancelled = { [self] in lock.withLock { cancelled.contains(request.id) } }
            var result = isCancelled() ? .failure(.cancelled) : work(request, isCancelled)
            if case let .success(message) = result, !helper.accepts(reply: message, to: request) { result = .failure(.internalError) }
            request.control.reporting(to: nil)
            let (answer, next) = lock.withLock { () -> ((() -> Void)?, IsolatedHelperRequest?) in
                expiries[request.id] = nil
                controls[request.id] = nil
                let next = waiting.isEmpty ? nil : waiting.removeFirst()
                if next == nil { idleWorkers.append(worker) }
                func refusal(_ code: IsolatedFailureCode) -> (() -> Void)? { session.fail(code, to: request.id).map { refusal in { self.send(refusal) } } }
                if cancelled.remove(request.id) != nil { return (refusal(.cancelled), next) }
                switch result {
                case let .success(message): return (session.uncheckedReply(message, to: request.id).map { reply in { self.sendReply(reply) } }, next)
                case let .failure(code): return (refusal(code), next)
                }
            }
            if let next { run(next, on: worker) }
            answer?()
        }
    }

    private func scheduleCheck() {
        guard let expiry = expiries.values.min(), expiry < nextCheck else { return }
        nextCheck = expiry
        watchdog.asyncAfter(deadline: .now() + max(0, expiry - ProcessInfo.processInfo.systemUptime)) { [self] in
            let isExpired = lock.withLock { () -> Bool in
                guard !expiries.values.contains(where: { $0 <= ProcessInfo.processInfo.systemUptime }) else { return true }
                nextCheck = .infinity
                scheduleCheck()
                return false
            }
            if isExpired { exit() }
        }
    }
}
