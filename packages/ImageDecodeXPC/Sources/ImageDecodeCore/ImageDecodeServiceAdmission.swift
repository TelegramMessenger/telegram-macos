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

    private struct Usage {
        var count = 0
        var bytes = 0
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
    private var usage: [AnyHashable: Usage] = [:]
    private var waiters: [Waiter] = []
    private var total = Usage()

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
        let owners = Set(usage.keys).union(waiters.map { $0.owner }).union([owner]).count
        let countShare = max(1, maximumCount / owners)
        let current = usage[owner] ?? Usage()
        var admitted = total.count < maximumCount && total.bytes <= maximumBytes - bytes
        admitted = admitted && current.count < countShare
        guard admitted else {
            if let index = waiters.firstIndex(where: { $0.owner == owner }) {
                waiters[index].bytes = max(waiters[index].bytes, bytes)
                waiters[index].seen = now
            } else {
                waiters.append(Waiter(owner: owner, bytes: bytes, seen: now))
            }
            return nil
        }
        waiters.removeAll { $0.owner == owner && bytes >= $0.bytes }
        usage[owner] = Usage(count: current.count + 1, bytes: current.bytes + bytes)
        total.count += 1
        total.bytes += bytes
        return Ticket { [weak self] in self?.release(owner: owner, bytes: bytes) }
    }

    private func release(owner: AnyHashable, bytes: Int) {
        lock.lock()
        if var current = usage[owner] {
            current.count -= 1
            current.bytes -= bytes
            usage[owner] = current.count == 0 ? nil : current
            total.count -= 1
            total.bytes -= bytes
        }
        lock.unlock()
    }
}
