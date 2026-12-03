import Foundation

public final class LocalAgentPasscodeGate {
    public static let shared = LocalAgentPasscodeGate()
    public static let didChange = Notification.Name("LocalAgentPasscodeGate.didChange")

    struct Lease {
        fileprivate let gate: LocalAgentPasscodeGate
        fileprivate let generation: UInt64

        var isValid: Bool {
            return gate.accepts(generation)
        }
    }

    private let lock = NSLock()
    private var locked: Bool
    private var generation: UInt64 = 0

    public init(locked: Bool = true) {
        self.locked = locked
    }

    public var isLocked: Bool {
        lock.lock()
        defer { lock.unlock() }
        return locked
    }

    public func setLocked(_ locked: Bool) {
        lock.lock()
        let changed = self.locked != locked
        if changed {
            self.locked = locked
            generation &+= 1
        }
        lock.unlock()
        if changed {
            NotificationCenter.default.post(name: LocalAgentPasscodeGate.didChange, object: self)
        }
    }

    public func authorizationCheck() -> () -> Bool {
        let operation = LocalAgentOperationAccess.current
        let lease = acquire()
        return { lease?.isValid == true && operation?.isValid != false }
    }

    func acquire() -> Lease? {
        lock.lock()
        defer { lock.unlock() }
        guard !locked else {
            return nil
        }
        return Lease(gate: self, generation: generation)
    }

    func invalidateOperations() {
        lock.lock()
        generation &+= 1
        lock.unlock()
    }

    private func accepts(_ generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !locked && self.generation == generation
    }
}

final class LocalAgentOperationAccess: NSObject {
    private static let threadKey = "LocalAgentOperationAccess.current"
    private let leases: [LocalAgentPasscodeGate.Lease?]
    private let parent: LocalAgentOperationAccess?

    init(gates: [LocalAgentPasscodeGate]) {
        self.leases = gates.map { $0.acquire() }
        self.parent = LocalAgentOperationAccess.current
    }

    var isValid: Bool {
        return parent?.isValid != false && leases.allSatisfy { $0?.isValid == true }
    }

    static var current: LocalAgentOperationAccess? {
        return Thread.current.threadDictionary[threadKey] as? LocalAgentOperationAccess
    }

    static var isAllowed: Bool {
        return current?.isValid ?? !LocalAgentPasscodeGate.shared.isLocked
    }

    func perform<T>(_ body: () -> T) -> T {
        let dictionary = Thread.current.threadDictionary
        let previous = dictionary[LocalAgentOperationAccess.threadKey]
        dictionary[LocalAgentOperationAccess.threadKey] = self
        defer { dictionary[LocalAgentOperationAccess.threadKey] = previous }
        return body()
    }
}
