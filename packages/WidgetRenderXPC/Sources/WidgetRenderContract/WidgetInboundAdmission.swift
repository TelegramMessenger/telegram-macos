import Foundation

public struct WidgetInboundRate {
    public static let maxMessagesPerSecond = 2000
    public static let maxBytesPerSecond = 32 << 20

    private let maxMessages: Int
    private let maxBytes: Int
    private var windowStart: Double = 0
    private var messages = 0
    private var bytes = 0

    public init(maxMessages: Int = WidgetInboundRate.maxMessagesPerSecond, maxBytes: Int = WidgetInboundRate.maxBytesPerSecond) {
        self.maxMessages = maxMessages
        self.maxBytes = maxBytes
    }

    public mutating func allows(_ size: Int, now: Double) -> Bool {
        if now - windowStart >= 1 {
            windowStart = now
            messages = 0
            bytes = 0
        }
        messages += 1
        bytes += size
        return messages <= maxMessages && bytes <= maxBytes
    }
}

public final class WidgetMainBudget {
    public static let maxBlocks = 1024
    public static let maxBytes = 64 << 20

    private let lock = NSLock()
    private var blocks = 0
    private var bytes = 0
    private var tripped = false

    public init() {}

    public func trip() {
        lock.lock()
        tripped = true
        lock.unlock()
    }

    public func take(_ size: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !tripped else {
            return false
        }
        guard blocks + 1 <= Self.maxBlocks, bytes + size <= Self.maxBytes else {
            tripped = true
            return false
        }
        blocks += 1
        bytes += size
        return true
    }

    public func give(_ size: Int) {
        lock.lock()
        blocks -= 1
        bytes -= size
        lock.unlock()
    }

    public var isTripped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return tripped
    }

    public var pending: (blocks: Int, bytes: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (blocks, bytes)
    }
}

public struct WidgetHeldSizes<Message> {
    public static var limit: Int { 64 }

    private var received = 0
    private var sizes: [(index: Int, message: Message)] = []
    private var answers: [Message] = []

    public init() {}

    public var isEmpty: Bool {
        return sizes.isEmpty
    }

    public mutating func hold(size message: Message) {
        received += 1
        sizes.append((received, message))
        if sizes.count > Self.limit {
            sizes.removeFirst(sizes.count - Self.limit)
        }
    }

    public mutating func hold(answer message: Message) -> Bool {
        guard !sizes.isEmpty else {
            return false
        }
        answers.append(message)
        return true
    }

    public mutating func releaseSizes(upTo index: Int = .max) -> [Message] {
        let ready = sizes.filter { $0.index <= index }
        sizes.removeAll { $0.index <= index }
        return ready.map { $0.message }
    }

    public mutating func releaseAnswers() -> [Message] {
        guard sizes.isEmpty else {
            return []
        }
        let ready = answers
        answers.removeAll()
        return ready
    }
}
