import Foundation

public final class DocumentBudget {
    private let lock = NSLock()
    private let maximumCount: Int
    private let maximumBytes: Int
    private var used = (count: 0, bytes: 0)

    public init(count: Int, bytes: Int) {
        maximumCount = count
        maximumBytes = bytes
    }

    public var usage: (count: Int, bytes: Int) { lock.withLock { used } }

    public func reserve(_ bytes: Int) -> Bool {
        lock.withLock {
            guard used.count < maximumCount, bytes <= maximumBytes - used.bytes else { return false }
            used = (used.count + 1, used.bytes + bytes)
            return true
        }
    }

    public func release(_ bytes: Int) { lock.withLock { used = (used.count - 1, used.bytes - bytes) } }
}
