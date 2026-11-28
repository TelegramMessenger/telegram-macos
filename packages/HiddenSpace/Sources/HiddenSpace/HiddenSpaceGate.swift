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
        self.lock.lock()
        self.generation &+= 1
        let superseded = self.pending
        self.pending = nil
        var start = false
        if let password = password, let fingerprint = fingerprint {
            self.pending = Request(generation: self.generation, password: password, fingerprint: fingerprint, completion: completion)
            if !self.isRunning {
                self.isRunning = true
                start = true
            }
        }
        self.lock.unlock()
        if let superseded = superseded {
            self.deliveryQueue.async {
                superseded.completion(.superseded)
            }
        }
        if password == nil {
            self.deliveryQueue.async {
                completion(.notMatched)
            }
        }
        if start {
            self.queue.async {
                self.drain()
            }
        }
    }

    public func cancel() {
        self.lock.lock()
        self.generation &+= 1
        let pending = self.pending
        self.pending = nil
        self.lock.unlock()
        if let pending = pending {
            self.deliveryQueue.async {
                pending.completion(.superseded)
            }
        }
    }

    private func isCurrent(_ request: Request) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.generation == request.generation
    }

    private func drain() {
        while true {
            self.lock.lock()
            guard let request = self.pending else {
                self.isRunning = false
                self.lock.unlock()
                return
            }
            self.pending = nil
            self.lock.unlock()

            let outcome = self.resolve(request)
            self.deliveryQueue.async {
                request.completion(self.isCurrent(request) ? outcome : .superseded)
            }
        }
    }

    private func resolve(_ request: Request) -> Outcome {
        let revision = self.store.revision()
        self.lock.lock()
        let known = revision != nil && revision == self.rejectedRevision && self.rejected.contains(request.fingerprint)
        let stale = self.generation != request.generation
        self.lock.unlock()
        if known {
            return .notMatched
        }
        if stale {
            return .superseded
        }
        let result = self.store.evaluate(password: request.password)
        if let slot = result.slot {
            return .matched(slot)
        }
        guard let revision = result.revision else {
            return .superseded
        }
        self.lock.lock()
        self.remember(request.fingerprint, revision: revision)
        self.lock.unlock()
        return .notMatched
    }

    private func remember(_ fingerprint: Data, revision: Data) {
        if revision != self.rejectedRevision {
            self.rejected.removeAll()
            self.rejectedRevision = revision
        }
        guard !self.rejected.contains(fingerprint) else {
            return
        }
        self.rejected.append(fingerprint)
        if self.rejected.count > HiddenSpaceGate.rejectedLimit {
            self.rejected.removeFirst()
        }
    }

    private func fingerprint(_ password: SecretBytes) -> Data {
        return self.fingerprintKey.withUnsafeBytes { key in
            let mac = HMACSHA256(key: key)
            mac.update(password)
            return mac.finalize().copyData()
        }
    }
}
