import Foundation

@_spi(CompilerService) public protocol LoomCompilerTransport: AnyObject {
    associatedtype Remote
    func start(onInvalidation: @escaping () -> Void)
    func remote(onError: @escaping (Error) -> Void) -> Remote?
    func invalidate()
}

@_spi(CompilerService) public enum LoomCompilerRequestFailure: Error {
    case coolingDown, unavailable, timedOut
}

@_spi(CompilerService) public final class LoomCompilerConnection<Transport: LoomCompilerTransport> {
    private let lock = NSLock()
    private let cooldown: TimeInterval
    private let makeTransport: () -> Transport
    private var transport: Transport?
    private var cooldownUntil = Date.distantPast
    private var connectedAt = Date.distantPast
    public var now: () -> Date = Date.init

    public init(cooldown: TimeInterval, makeTransport: @escaping () -> Transport) {
        self.cooldown = cooldown
        self.makeTransport = makeTransport
    }

    deinit { transport?.invalidate() }

    public func request<Reply>(timeout: TimeInterval, onError: @escaping (Error) -> Reply, send: (Transport.Remote, LoomCompilerReply<Reply>) -> Void) -> Result<Reply, LoomCompilerRequestFailure> {
        guard !coolingDown else { return .failure(.coolingDown) }
        let reply = LoomCompilerReply<Reply>()
        guard let (remote, active) = acquire(onError: { reply.resolve(onError($0)) }) else { return .failure(.unavailable) }
        send(remote, reply)
        guard let value = reply.wait(timeout: timeout) else {
            reset(throttled: true, onlyIf: active)
            return .failure(.timedOut)
        }
        return .success(value)
    }

    public func remote(onError: @escaping (Error) -> Void) -> Transport.Remote? { return acquire(onError: onError)?.remote }

    private var coolingDown: Bool {
        lock.lock()
        defer { lock.unlock() }
        return now() < cooldownUntil
    }

    private func acquire(onError: @escaping (Error) -> Void) -> (remote: Transport.Remote, transport: Transport)? {
        lock.lock()
        defer { lock.unlock() }
        let active = transport ?? connect()
        guard let remote = active.remote(onError: onError) else { return nil }
        return (remote, active)
    }

    private func connect() -> Transport {
        let created = makeTransport()
        created.start { [weak self, weak created] in
            guard let created else { return }
            self?.reset(throttled: false, onlyIf: created)
        }
        transport = created
        connectedAt = now()
        return created
    }

    private func reset(throttled: Bool, onlyIf expected: Transport) {
        lock.lock()
        guard transport === expected else {
            lock.unlock()
            return
        }
        transport = nil
        let current = now()
        if throttled || current.timeIntervalSince(connectedAt) < cooldown {
            cooldownUntil = max(cooldownUntil, max(current, connectedAt).addingTimeInterval(cooldown))
        }
        lock.unlock()
        expected.invalidate()
    }
}

@_spi(CompilerService) public enum LoomCompilerResponse: Equatable {
    case compiled(document: Data, sourceMap: Data, warnings: Data?)
    case failed(message: String, line: Int, column: Int)
    case malformed

    public init(document: Data?, sourceMap: Data?, warnings: Data?, message: String?, line: Int32, column: Int32) {
        if let document, let sourceMap, message == nil, line == 0, column == 0 {
            self = .compiled(document: document, sourceMap: sourceMap, warnings: warnings)
        } else if document == nil, sourceMap == nil, warnings == nil {
            self = .failed(message: LoomCompilerXPCInterface.boundedDiagnostic(message ?? "compile failed"), line: max(0, Int(line)), column: max(0, Int(column)))
        } else {
            self = .malformed
        }
    }
}

@_spi(CompilerService) public final class LoomCompilerReply<Value> {
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private var result: Value?

    public init() {}

    public func resolve(_ value: Value) {
        lock.lock()
        guard result == nil else {
            lock.unlock()
            return
        }
        result = value
        lock.unlock()
        ready.signal()
    }

    public func wait(timeout: TimeInterval) -> Value? {
        guard ready.wait(timeout: .now() + timeout) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}
