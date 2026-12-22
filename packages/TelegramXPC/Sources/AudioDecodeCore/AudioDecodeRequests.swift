import Foundation

public enum AudioDecodeClientError: Error, Equatable {
    case unavailable
    case timeout
    case connection
    case invalidReply
    case rejected(AudioDecodeFailure)
}

public protocol AudioDecodeTransport: AnyObject {
    func start(onFailure: @escaping () -> Void)
    func invalidate()
}

public final class AudioDecodeRequests<Transport: AudioDecodeTransport> {
    public typealias Completion = (Result<Data, AudioDecodeClientError>) -> Void

    public let queue = DispatchQueue(label: "org.telegram.audiodecode.client")
    public var idleTimeout: TimeInterval = 30
    public private(set) var transport: Transport?
    private(set) var reservedBytes = 0
    private let maximumRequests: Int
    private let maximumBytes: Int
    private let makeTransport: () -> Transport
    private var pending: [UUID: (transport: Transport, bytes: Int, timeout: DispatchWorkItem, completion: Completion)] = [:]
    private var idleWorkItem: DispatchWorkItem?

    public init(maximumRequests: Int = AudioDecodeServiceInterface.maximumConnections,
                maximumBytes: Int = AudioDecodeServiceInterface.maximumReplyBytes,
                makeTransport: @escaping () -> Transport) {
        self.maximumRequests = maximumRequests
        self.maximumBytes = maximumBytes
        self.makeTransport = makeTransport
    }

    deinit {
        idleWorkItem?.cancel()
        let entries = Array(pending.values)
        pending.removeAll()
        transport?.invalidate()
        for entry in entries {
            entry.timeout.cancel()
            entry.completion(.failure(.connection))
        }
    }

    public func begin(timeout: TimeInterval, completion: @escaping Completion, send: @escaping (Transport, UUID) -> Bool) {
        queue.async { [self] in
            guard pending.count < maximumRequests else { return completion(.failure(.rejected(.busy))) }
            let id = UUID()
            let transport = currentTransport()
            idleWorkItem?.cancel()
            idleWorkItem = nil
            let timeoutItem = DispatchWorkItem { [weak self, weak transport] in
                guard let self, self.isPending(id) else { return }
                self.finish(id, .failure(.timeout))
                if let transport { self.fail(transport) }
            }
            pending[id] = (transport, 0, timeoutItem, completion)
            queue.asyncAfter(deadline: .now() + timeout, execute: timeoutItem)
            if !send(transport, id) { fail(transport) }
        }
    }

    public func isPending(_ id: UUID) -> Bool { pending[id] != nil }

    public func reserve(_ bytes: Int, for id: UUID) -> Bool {
        guard pending[id]?.bytes == 0, bytes <= maximumBytes - reservedBytes else { return false }
        pending[id]?.bytes = bytes
        reservedBytes += bytes
        return true
    }

    public func finish(_ id: UUID, _ result: Result<Data, AudioDecodeClientError>) {
        guard let entry = pending.removeValue(forKey: id) else { return }
        entry.timeout.cancel()
        reservedBytes -= entry.bytes
        entry.completion(result)
        scheduleIdleRelease()
    }

    private func currentTransport() -> Transport {
        if let transport { return transport }
        let created = makeTransport()
        created.start { [weak self, weak created] in
            self?.queue.async { [weak self, weak created] in
                if let created { self?.fail(created) }
            }
        }
        transport = created
        return created
    }

    private func fail(_ failed: Transport) {
        if transport === failed { transport = nil }
        for (id, entry) in pending where entry.transport === failed {
            finish(id, .failure(.connection))
        }
        failed.invalidate()
    }

    private func scheduleIdleRelease() {
        idleWorkItem?.cancel()
        idleWorkItem = nil
        guard pending.isEmpty, transport != nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pending.isEmpty, let transport = self.transport else { return }
            self.idleWorkItem = nil
            self.transport = nil
            transport.invalidate()
        }
        idleWorkItem = work
        queue.asyncAfter(deadline: .now() + idleTimeout, execute: work)
    }
}
