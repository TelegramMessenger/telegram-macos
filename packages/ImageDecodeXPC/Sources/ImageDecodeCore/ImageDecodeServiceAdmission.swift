import Foundation
import ImageDecodeValidation

public final class ImageDecodeServiceAdmission {
    public final class Ticket {
        private let lock = NSLock()
        private var releaseAction: (() -> Void)?

        public init(release: @escaping () -> Void) { releaseAction = release }

        deinit { release() }

        public func release() {
            lock.lock()
            let action = releaseAction
            releaseAction = nil
            lock.unlock()
            action?()
        }
    }

    private struct Waiter {
        let owner: AnyHashable
        var bytes: Int
        var seen: TimeInterval
    }

    private let lock = NSLock()
    private let maximumCount: Int
    private let maximumBytes: Int
    private let clock: () -> TimeInterval
    private var counts: [AnyHashable: Int] = [:]
    private var waiters: [Waiter] = []
    private var totalCount = 0
    private var totalBytes = 0

    public init(maximumCount: Int = ImageDecodeLimits.maximumPending, maximumBytes: Int = ImageDecodeLimits.maximumPendingBytes, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.maximumCount = maximumCount
        self.maximumBytes = maximumBytes
        self.clock = clock
    }

    public func removeWaiter(_ owner: AnyHashable) {
        lock.lock()
        waiters.removeAll { $0.owner == owner }
        lock.unlock()
    }

    public func reserve(owner: AnyHashable, bytes: Int) -> Ticket? {
        guard bytes > 0, bytes <= maximumBytes else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        waiters.removeAll { now - $0.seen > 5 }
        let owners = Set(counts.keys).union(waiters.map { $0.owner }).union([owner]).count
        let countShare = max(1, maximumCount / owners)
        let count = counts[owner] ?? 0
        guard totalCount < maximumCount, totalBytes <= maximumBytes - bytes, count < countShare else {
            if let index = waiters.firstIndex(where: { $0.owner == owner }) {
                waiters[index].bytes = max(waiters[index].bytes, bytes)
                waiters[index].seen = now
            } else {
                waiters.append(Waiter(owner: owner, bytes: bytes, seen: now))
            }
            return nil
        }
        waiters.removeAll { $0.owner == owner && bytes >= $0.bytes }
        counts[owner] = count + 1
        totalCount += 1
        totalBytes += bytes
        return Ticket { [weak self] in self?.release(owner: owner, bytes: bytes) }
    }

    private func release(owner: AnyHashable, bytes: Int) {
        lock.lock()
        if let count = counts[owner] {
            counts[owner] = count == 1 ? nil : count - 1
            totalCount -= 1
            totalBytes -= bytes
        }
        lock.unlock()
    }
}
