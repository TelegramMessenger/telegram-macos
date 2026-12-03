import Foundation

public final class AIAssistantRestoreTracker {
    private let lock = NSLock()
    private var names = Set<String>()
    private var observers: [NSObjectProtocol] = []

    public init() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AIAssistantEncryptedStorage.didUnlock, object: nil, queue: nil) { [weak self] _ in
                self?.removeAll()
            },
            center.addObserver(forName: LocalAgentPasscodeGate.didChange, object: LocalAgentPasscodeGate.shared, queue: nil) { [weak self] _ in
                if !LocalAgentPasscodeGate.shared.isLocked {
                    self?.removeAll()
                }
            },
        ]
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    public func contains(_ name: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return names.contains(name)
    }

    @discardableResult
    public func insert(_ name: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return names.insert(name).inserted
    }

    public func removeAll() {
        lock.lock()
        names.removeAll()
        lock.unlock()
    }
}
