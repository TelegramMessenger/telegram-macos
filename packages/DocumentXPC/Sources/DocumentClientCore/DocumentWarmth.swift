import DocumentRecords
import Foundation
import PlatformServices

public final class DocumentLossBudget {
    public static let process = DocumentLossBudget()
    public static let maximumWarmupFailures = 6

    private let lock = NSLock()
    private var failures = 0

    public init() {}

    public var allowsWarmth: Bool { failureCount < Self.maximumWarmupFailures }
    var failureCount: Int { lock.withLock { failures } }

    func recordFailure() -> Bool {
        lock.withLock {
            failures += 1
            return failures == Self.maximumWarmupFailures
        }
    }
}

public final class DocumentWarmth {
    private final class Hold {
        var parts: DocumentWarmupParts
        init(_ parts: DocumentWarmupParts) { self.parts = parts }
    }

    private let queue = DispatchQueue(label: "org.telegram.Document.warmth", qos: .userInitiated)
    private let service: () -> IsolatedService
    private let parts: DocumentWarmupParts
    private let budget: DocumentLossBudget
    private let message: (DocumentWarmupParts) -> IsolatedMessage?
    private let prewarmDisplayProfile: () -> Void
    private let note: (String) -> Void
    private var holds: [ObjectIdentifier: Hold] = [:]
    private var lease: IsolatedLease?
    private var warmUp: (handle: IsolatedRequestHandle, parts: DocumentWarmupParts)?
    private var waiting: [(parts: DocumentWarmupParts, completion: (Bool) -> Void)] = []
    private var losses = 0
    private var isRetrying = false
    public var retryInterval: TimeInterval = 1
    var maximumRetryInterval: TimeInterval = 60

    public init(service: @escaping () -> IsolatedService, parts: DocumentWarmupParts, budget: DocumentLossBudget, message: @escaping (DocumentWarmupParts) -> IsolatedMessage?,
                prewarmDisplayProfile: @escaping () -> Void, note: @escaping (String) -> Void) {
        self.service = service
        self.parts = parts
        self.budget = budget
        self.message = message
        self.prewarmDisplayProfile = prewarmDisplayProfile
        self.note = note
    }

    public func prepare(completion: ((Bool) -> Void)?) {
        queue.async { [weak self] in
            guard let self, self.budget.allowsWarmth, self.waiting.count < DocumentLimits.maximumQueued else { return completion?(false) ?? () }
            self.waiting.append((self.parts, completion ?? { _ in }))
            self.start(self.parts)
        }
    }

    public func hold(prewarm: Bool) -> DocumentCancellation {
        let cancellation = DocumentCancellation(), hold = Hold(prewarm ? parts : [])
        queue.async { [weak self] in
            guard let self, !cancellation.isCancelled else { return }
            self.holds[ObjectIdentifier(hold)] = hold
            self.keep()
            cancellation.install { [weak self] in
                self?.queue.async { [weak self] in
                    self?.holds[ObjectIdentifier(hold)] = nil
                    if self?.holds.isEmpty == true { self?.lease = nil }
                }
            }
        }
        return cancellation
    }

    public func yield() {
        queue.async { [weak self] in self?.warmUp?.handle.cancel() }
    }

    public func succeeded() {
        queue.async { [weak self] in self?.losses = 0 }
    }

    private func keep() {
        guard !holds.isEmpty, budget.allowsWarmth else { return }
        if lease == nil {
            lease = service().lease { [weak self] in self?.queue.async { [weak self] in self?.lost() } }
        }
        start(holds.values.reduce(into: []) { $0.formUnion($1.parts) })
    }

    private func lost() {
        lease = nil
        guard !holds.isEmpty, budget.allowsWarmth, !isRetrying else { return }
        isRetrying = true
        let delay = min(maximumRetryInterval, retryInterval * Double(1 << min(losses, 16)))
        losses += 1
        note("lost while warm, retrying in \(String(format: "%.2f", delay)) s")
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.isRetrying = false
            self?.keep()
        }
    }

    private func start(_ parts: DocumentWarmupParts) {
        guard warmUp == nil, let message = self.message(parts) else { return }
        let operation: DocumentOperation = parts == .subject ? .warmUpSubject : .warmUp
        let handle = service().submit(operation.id, message: message, timeout: DocumentLimits.watchdog, priority: .user) { [weak self] result in
            self?.queue.async { [weak self] in self?.finish(parts, result) }
        }
        warmUp = (handle, parts)
        if parts.contains(.pdf) { prewarmDisplayProfile() }
    }

    private func finish(_ parts: DocumentWarmupParts, _ result: Result<IsolatedMessage, IsolatedServiceError>) {
        warmUp = nil
        let finished = waiting.filter { parts.isSuperset(of: $0.parts) }
        waiting.removeAll { parts.isSuperset(of: $0.parts) }
        switch result {
        case .success: losses = 0
        case .failure(.cancelled), .failure(.overloaded): break
        case let .failure(error):
            note("warmup failed: \(error)")
            if budget.recordFailure() { note("warmup breaker open after \(DocumentLossBudget.maximumWarmupFailures) failures; warmth stops for this process") }
        }
        let isReady = (try? result.get()) != nil
        finished.forEach { $0.completion(isReady) }
        waiting.first.map { start($0.parts) }
    }
}
