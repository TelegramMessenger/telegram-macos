import Foundation
import TelegramRust

public struct WidgetInboundRate {
    public static let maxMessagesPerSecond = 2000
    public static let maxBytesPerSecond = 32 << 20

    private var state: [UInt8]

    public init(maxMessages: Int = WidgetInboundRate.maxMessagesPerSecond, maxBytes: Int = WidgetInboundRate.maxBytesPerSecond) {
        state = WidgetRustRule.words([WidgetRustRule.u(maxMessages), WidgetRustRule.u(maxBytes), 0, 0, 0])
    }

    public mutating func allows(_ size: Int, now: Double) -> Bool {
        WidgetRustRule.decide(.inboundRateAllows, &state, [WidgetRustRule.u(size), now.bitPattern]) ?? false
    }
}

public final class WidgetMainBudget {
    public static let maxBlocks = 1024
    public static let maxBytes = 64 << 20

    private let lock = NSLock()
    private var state = [UInt8](repeating: 0, count: 17)

    public init() {}

    private func sync<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    public func trip() { sync { state[16] = 1 } }
    public var isTripped: Bool { sync { state[16] != 0 } }
    public func take(_ size: Int) -> Bool { step(.mainBudgetTake, size) }
    public func give(_ size: Int) { _ = step(.mainBudgetGive, size) }

    public var pending: (blocks: Int, bytes: Int) {
        sync {
            var r = TelegramRustReader(state)
            guard let blocks = r.i64(), let bytes = r.i64() else { return (0, 0) }
            return (blocks, bytes)
        }
    }

    private func step(_ op: WidgetRuleOp, _ size: Int) -> Bool {
        sync {
            guard let ok = WidgetRustRule.decide(op, &state, [WidgetRustRule.u(size)]) else {
                state[16] = 1
                return false
            }
            return ok
        }
    }
}

@_spi(WidgetRenderXPC)
public struct WidgetDiagGate {
    private var state = [UInt8](repeating: 0, count: 24)

    public init() {}

    public mutating func admit(now: Double) -> Bool {
        WidgetRustRule.decide(.diagGateAdmit, &state, [now.bitPattern]) ?? false
    }

    public mutating func finish() {
        _ = WidgetRustRule.step(.diagGateFinish, &state)
    }
}

@_spi(WidgetRenderXPC)
public enum WidgetInboundAdmission {
    public static func allowsMessage(type: String?, eventType: String?, size: Int) -> Bool {
        var input = WidgetRustRule.words([WidgetRustRule.u(size)])
        input.append(eventType == "input" ? 1 : 0)
        if let type, type.utf8.count <= 16 {
            input.append(contentsOf: type.utf8)
        }
        return WidgetRustRule.check(.inboundMessageAllows, input)
    }

    public static func messageCost(sourceBytes: Int, payloadBytes: Int, nodes: Int, minimumSourceBytes: Int) -> Int? {
        let input = WidgetRustRule.words([WidgetRustRule.u(sourceBytes), WidgetRustRule.u(payloadBytes), WidgetRustRule.u(nodes), WidgetRustRule.u(minimumSourceBytes)])
        return WidgetRustRule.i64(.inboundMessageCost, input).flatMap { $0 >= 0 ? $0 : nil }
    }
}

public struct WidgetHeldSizes<Message> {
    public static var limit: Int { 64 }

    private var state = [UInt8](repeating: 0, count: 16)
    private var sizes: [Message] = []
    private var answers: [Message] = []

    public init() {}

    public var isEmpty: Bool { sizes.isEmpty }

    public mutating func hold(size message: Message) {
        guard let drop = WidgetRustRule.decide(.heldSizesHold, &state, []) else { return }
        sizes.append(message)
        if drop { sizes.removeFirst() }
    }

    public mutating func hold(answer message: Message) -> Bool {
        guard !sizes.isEmpty else { return false }
        answers.append(message)
        return true
    }

    public mutating func releaseSizes(upTo index: Int = .max) -> [Message] {
        guard let count = WidgetRustRule.stepCount(.heldSizesRelease, &state, [WidgetRustRule.u(index)]), count <= sizes.count else { return [] }
        let ready = Array(sizes.prefix(count))
        sizes.removeFirst(count)
        return ready
    }

    public mutating func releaseAnswers() -> [Message] {
        guard sizes.isEmpty else { return [] }
        let ready = answers
        answers.removeAll()
        return ready
    }
}
