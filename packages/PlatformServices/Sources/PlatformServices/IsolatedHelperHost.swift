import Foundation

public final class IsolatedHelperHost {
    public typealias Work = (_ request: IsolatedHelperRequest, _ isCancelled: @escaping () -> Bool) -> Result<Data, IsolatedFailureCode>

    static let watchdogMargin: TimeInterval = 1
    private let watchdog = DispatchQueue(label: "org.telegram.IsolatedHelper.watchdog", qos: .userInteractive)
    private let lock = NSLock()
    private var session: IsolatedHelperSession
    private var cancelled: Set<UInt64> = []
    private var idleWorkers: [DispatchQueue]
    private let send: (Data) -> Void
    private let exit: () -> Void
    private let work: Work

    public init(helper: IsolatedHelper, send: @escaping (Data) -> Void, exit: @escaping () -> Void, work: @escaping Work) {
        session = IsolatedHelperSession(helper: helper)
        idleWorkers = (0..<helper.maximumConcurrentRequests).map { _ in DispatchQueue(label: "org.telegram.IsolatedHelper.work", qos: .userInitiated) }
        self.send = send
        self.exit = exit
        self.work = work
    }

    public func receive(_ bytes: Data) {
        let received = lock.withLock { () -> [IsolatedHelperSession.Event]? in
            guard let events = try? session.receive(bytes) else { return nil }
            for case let .cancel(id) in events { cancelled.insert(id) }
            return events
        }
        guard let events = received else { return exit() }
        for event in events {
            switch event {
            case .start: lock.withLock { session.ready() }.map(send)
            case let .request(request): run(request)
            case .cancel: continue
            case let .respond(bytes): send(bytes)
            }
        }
    }

    private func run(_ request: IsolatedHelperRequest) {
        guard let worker = lock.withLock({ idleWorkers.popLast() }) else { return exit() }
        let expiry = DispatchWorkItem(block: exit)
        watchdog.asyncAfter(deadline: .now() + request.timeLimit + Self.watchdogMargin, execute: expiry)
        worker.async { [self] in
            let isCancelled = { [self] in lock.withLock { cancelled.contains(request.id) } }
            let result = isCancelled() ? .failure(.cancelled) : work(request, isCancelled)
            expiry.cancel()
            let answer = lock.withLock { () -> Data? in
                idleWorkers.append(worker)
                if cancelled.remove(request.id) != nil { return session.fail(.cancelled, to: request.id) }
                switch result {
                case let .success(payload): return session.reply(payload, to: request.id)
                case let .failure(code): return session.fail(code, to: request.id)
                }
            }
            answer.map(send)
        }
    }
}
