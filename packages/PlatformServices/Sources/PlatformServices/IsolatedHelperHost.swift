import Foundation

public final class IsolatedHelperHost {
    public typealias Work = (_ request: IsolatedHelperRequest, _ isCancelled: @escaping () -> Bool) -> Result<Data, IsolatedFailureCode>
    public typealias MessageWork = (_ request: IsolatedHelperRequest, _ isCancelled: @escaping () -> Bool) -> Result<IsolatedMessage, IsolatedFailureCode>

    static let watchdogMargin: TimeInterval = 1
    private let watchdog = DispatchQueue(label: "org.telegram.IsolatedHelper.watchdog", qos: .userInteractive)
    private let lock = NSLock()
    private var session: IsolatedHelperSession
    private var cancelled: Set<UInt64> = []
    private var expiries: [UInt64: TimeInterval] = [:]
    private var nextCheck = TimeInterval.infinity
    private var idleWorkers: [DispatchQueue]
    private let send: (IsolatedMessage) -> Void
    private let exit: () -> Void
    private let work: MessageWork

    public convenience init(helper: IsolatedHelper, send: @escaping (Data) -> Void, exit: @escaping () -> Void, work: @escaping Work) {
        self.init(helper: helper, sendMessage: { send($0.data) }, exit: exit, messageWork: { request, isCancelled in work(request, isCancelled).map { IsolatedMessage($0) } })
    }

    public init(helper: IsolatedHelper, sendMessage send: @escaping (IsolatedMessage) -> Void, exit: @escaping () -> Void, messageWork work: @escaping MessageWork) {
        session = IsolatedHelperSession(helper: helper)
        idleWorkers = (0..<helper.maximumConcurrentRequests).map { _ in DispatchQueue(label: "org.telegram.IsolatedHelper.work", qos: .userInitiated) }
        self.send = send
        self.exit = exit
        self.work = work
    }

    public func receive(_ bytes: Data) { receive(bytes, attachments: IsolatedAttachments()) }

    public func receive(_ bytes: Data, attachments: IsolatedAttachments) {
        let received = lock.withLock { () -> [IsolatedHelperSession.Event]? in
            guard let events = try? session.receive(bytes, attachments: attachments) else { return nil }
            for case let .cancel(id) in events { cancelled.insert(id) }
            return events
        }
        guard let events = received else { return exit() }
        for event in events {
            switch event {
            case .start: lock.withLock { session.ready() }.map(send)
            case let .request(request): run(request)
            case .cancel: continue
            case let .respond(message): send(message)
            }
        }
    }

    private func run(_ request: IsolatedHelperRequest) {
        let idle = lock.withLock { () -> DispatchQueue? in
            expiries[request.id] = ProcessInfo.processInfo.systemUptime + request.timeLimit + Self.watchdogMargin
            scheduleCheck()
            return idleWorkers.popLast()
        }
        guard let worker = idle else { return exit() }
        worker.async { [self] in
            let isCancelled = { [self] in lock.withLock { cancelled.contains(request.id) } }
            let result = isCancelled() ? .failure(.cancelled) : work(request, isCancelled)
            let answer = lock.withLock { () -> IsolatedMessage? in
                expiries[request.id] = nil
                idleWorkers.append(worker)
                if cancelled.remove(request.id) != nil { return session.fail(.cancelled, to: request.id) }
                switch result {
                case let .success(message): return session.reply(message, to: request.id)
                case let .failure(code): return session.fail(code, to: request.id)
                }
            }
            answer.map(send)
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
