import ContentDigest
import Foundation

public final class HiddenSpaceGate {
    public enum Outcome {
        case notMatched
        case matched(HiddenSpaceSlot)
        case superseded
    }

    private struct Request {
        let generation: UInt64
        let password: SecretBytes
        let fingerprint: Data
        let completion: (Outcome) -> Void
    }

    private static let rejectedLimit = 64

    private let store: HiddenSpaceStore
    private let queue: DispatchQueue
    private let deliveryQueue: DispatchQueue
    private let fingerprintKey: SecretBytes
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var pending: Request?
    private var isRunning = false
    private var rejected: [Data] = []
    private var rejectedRevision: Data?

    public init(store: HiddenSpaceStore, deliveryQueue: DispatchQueue = .main, qos: DispatchQoS = .userInitiated) {
        self.store = store
        self.deliveryQueue = deliveryQueue
        self.queue = DispatchQueue(label: "HiddenSpaceGate", qos: qos)
        self.fingerprintKey = (try? HiddenSpaceCrypto.randomSecret(count: 32)) ?? SecretBytes(count: 32)
    }

    public func evaluate(_ query: String, completion: @escaping (Outcome) -> Void) {
        let password = HiddenSpacePhrase.normalizedBytes(query)
        let fingerprint = password.map(self.fingerprint)
        let (superseded, start): (Request?, Bool) = self.lock.withLock {
            self.generation &+= 1
            let previous = self.pending
            self.pending = nil
            guard let password, let fingerprint else { return (previous, false) }
            self.pending = Request(generation: self.generation, password: password, fingerprint: fingerprint, completion: completion)
            if self.isRunning { return (previous, false) }
            self.isRunning = true
            return (previous, true)
        }
        if let superseded { self.deliver(superseded.completion, .superseded) }
        if password == nil { self.deliver(completion, .notMatched) }
        if start { self.queue.async { self.drain() } }
    }

    public func cancel() {
        let pending = self.lock.withLock { () -> Request? in
            self.generation &+= 1
            defer { self.pending = nil }
            return self.pending
        }
        if let pending { self.deliver(pending.completion, .superseded) }
    }

    private func isCurrent(_ request: Request) -> Bool { self.lock.withLock { self.generation == request.generation } }

    private func deliver(_ completion: @escaping (Outcome) -> Void, _ outcome: Outcome) {
        self.deliveryQueue.async { completion(outcome) }
    }

    private func drain() {
        while let request = self.lock.withLock({ () -> Request? in
            guard let request = self.pending else {
                self.isRunning = false
                return nil
            }
            self.pending = nil
            return request
        }) {
            let outcome = self.resolve(request)
            self.deliveryQueue.async { request.completion(self.isCurrent(request) ? outcome : .superseded) }
        }
    }

    private func resolve(_ request: Request) -> Outcome {
        let revision = self.store.revision()
        let (known, stale) = self.lock.withLock {
            (revision != nil && revision == self.rejectedRevision && self.rejected.contains(request.fingerprint), self.generation != request.generation)
        }
        if known { return .notMatched }
        if stale { return .superseded }
        let result = self.store.evaluate(password: request.password)
        if let slot = result.slot { return .matched(slot) }
        guard let revision = result.revision else { return .superseded }
        self.lock.withLock { self.remember(request.fingerprint, revision: revision) }
        return .notMatched
    }

    private func remember(_ fingerprint: Data, revision: Data) {
        if revision != self.rejectedRevision {
            self.rejected.removeAll()
            self.rejectedRevision = revision
        }
        guard !self.rejected.contains(fingerprint) else { return }
        self.rejected.append(fingerprint)
        if self.rejected.count > HiddenSpaceGate.rejectedLimit { self.rejected.removeFirst() }
    }

    private func fingerprint(_ password: SecretBytes) -> Data {
        var mac = self.fingerprintKey.withBytes(SHA256MAC.init)
        password.withBytes { mac.update($0) }
        var tag = mac.finalizeAndWipe()
        defer { SecretBytes.wipe(&tag) }
        return Data(tag)
    }
}
