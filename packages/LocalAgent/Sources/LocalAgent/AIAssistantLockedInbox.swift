import Foundation

public final class AIAssistantLockedInbox {
    public enum Outcome {
        case delivered
        case queued
        case full
    }

    public static let shared = AIAssistantLockedInbox()
    public static let defaultCountLimit = 200
    public static let defaultByteLimit = 64 * 1024 * 1024

    private let lock = NSLock()
    private var held: [(delivery: () -> Void, bytes: Int, account: Int64?)] = []
    private var heldBytes = 0
    private var observer: NSObjectProtocol?
    private var removalObserver: NSObjectProtocol?
    private var draining = false
    private let countLimit: Int
    private let byteLimit: Int

    public init(countLimit: Int = AIAssistantLockedInbox.defaultCountLimit, byteLimit: Int = AIAssistantLockedInbox.defaultByteLimit) {
        self.countLimit = countLimit
        self.byteLimit = byteLimit
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return held.count
    }

    public var bytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return heldBytes
    }

    public func whenUnlocked(bytes: Int = 0, account: Int64? = nil, _ delivery: @escaping () -> Void) -> Outcome {
        if !AIAssistantEncryptedStorage.isLocked, count == 0 {
            delivery()
            return .delivered
        }
        guard admit(bytes: bytes) else {
            return .full
        }
        append({ [weak self] in self?.redeliver(bytes: bytes, account: account, delivery) }, bytes: bytes, account: account)
        return .queued
    }

    public func hold(account: Int64? = nil, _ delivery: @escaping () -> Void) {
        append(delivery, bytes: 0, account: account)
    }

    public func drop(accounts: Set<Int64>?) {
        lock.lock()
        let kept = held.filter { item in
            guard let accounts else { return false }
            return item.account.map { !accounts.contains($0) } ?? true
        }
        held = kept
        heldBytes = kept.reduce(0) { $0 + $1.bytes }
        lock.unlock()
    }

    private func redeliver(bytes: Int, account: Int64?, _ delivery: @escaping () -> Void) {
        guard AIAssistantEncryptedStorage.isLocked else {
            delivery()
            return
        }
        append({ [weak self] in self?.redeliver(bytes: bytes, account: account, delivery) }, bytes: bytes, account: account)
    }

    private func admit(bytes: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return held.count < countLimit && heldBytes + bytes <= byteLimit
    }

    private func append(_ delivery: @escaping () -> Void, bytes: Int, account: Int64?) {
        lock.lock()
        held.append((delivery, bytes, account))
        heldBytes += bytes
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: AIAssistantEncryptedStorage.didUnlock, object: nil, queue: nil) { [weak self] _ in
                self?.scheduleDrain()
            }
            removalObserver = NotificationCenter.default.addObserver(forName: LocalAgentAccountLifecycle.didRemoveAccounts, object: nil, queue: nil) { [weak self] notification in
                self?.drop(accounts: LocalAgentAccountLifecycle.removed(notification))
            }
        }
        lock.unlock()
        if !AIAssistantEncryptedStorage.isLocked {
            scheduleDrain()
        }
    }

    private func scheduleDrain() {
        lock.lock()
        let start = !draining && !held.isEmpty
        draining = draining || start
        lock.unlock()
        guard start else { return }
        DispatchQueue.main.async { [weak self] in
            self?.drainNext()
        }
    }

    private func drainNext() {
        lock.lock()
        guard !held.isEmpty, !AIAssistantEncryptedStorage.isLocked else {
            draining = false
            lock.unlock()
            return
        }
        let next = held.removeFirst()
        heldBytes -= next.bytes
        let more = !held.isEmpty
        if !more {
            draining = false
        }
        lock.unlock()
        next.delivery()
        if more {
            DispatchQueue.main.async { [weak self] in
                self?.drainNext()
            }
        }
    }
}
