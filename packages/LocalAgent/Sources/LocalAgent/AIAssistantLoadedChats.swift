import Foundation

public struct AIAssistantChatHolds: OptionSet {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let temporary = AIAssistantChatHolds(rawValue: 1 << 0)
    public static let unsaved = AIAssistantChatHolds(rawValue: 1 << 1)
    public static let storage = AIAssistantChatHolds(rawValue: 1 << 2)
    public static let viewed = AIAssistantChatHolds(rawValue: 1 << 3)
    public static let working = AIAssistantChatHolds(rawValue: 1 << 4)
    public static let retry = AIAssistantChatHolds(rawValue: 1 << 5)
    public static let composing = AIAssistantChatHolds(rawValue: 1 << 6)
    public static let attached = AIAssistantChatHolds(rawValue: 1 << 7)
}

public struct AIAssistantLaunchChat {
    public let current: Int32
    public private(set) var settled = false

    public init(current: Int32, settled: Bool = false) {
        self.current = current
        self.settled = settled
    }

    public mutating func markSettled() {
        settled = true
    }

    public mutating func settle(current now: Int32, showing: Bool) -> Bool {
        guard !settled else {
            return false
        }
        settled = true
        return now == current && !showing
    }
}

public final class AIAssistantLoadedChats<Value: AnyObject> {
    private final class Released {
        weak var value: Value?

        init(_ value: Value) {
            self.value = value
        }
    }

    public let idleLimit: TimeInterval
    private let clock: () -> TimeInterval
    private var held: [Int32: Value] = [:]
    private var released: [Int32: Released] = [:]
    private var active: [Int32: TimeInterval] = [:]

    public init(idleLimit: TimeInterval, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.idleLimit = idleLimit
        self.clock = clock
    }

    public func value(_ id: Int32) -> Value? {
        if let value = held[id] {
            active[id] = clock()
            return value
        }
        guard let value = released.removeValue(forKey: id)?.value else {
            return nil
        }
        held[id] = value
        active[id] = clock()
        return value
    }

    public func peek(_ id: Int32) -> Value? {
        if let value = held[id] {
            return value
        }
        return released[id]?.value
    }

    public func insert(_ value: Value, for id: Int32) {
        assert(peek(id) == nil || peek(id) === value)
        released.removeValue(forKey: id)
        held[id] = value
        active[id] = clock()
    }

    @discardableResult
    public func remove(_ id: Int32) -> Value? {
        let value = held.removeValue(forKey: id) ?? released[id]?.value
        released.removeValue(forKey: id)
        active.removeValue(forKey: id)
        return value
    }

    public var all: [Value] {
        return Array(held.values) + released.values.compactMap { $0.value }
    }

    public var heldIds: Set<Int32> {
        return Set(held.keys)
    }

    public var liveIds: Set<Int32> {
        return heldIds.union(released.compactMap { $0.value.value == nil ? nil : $0.key })
    }

    @discardableResult
    public func release(force: Bool, keep: (Int32, Value) -> Bool) -> [Int32] {
        let now = clock()
        var gone: [Int32] = []
        for (id, value) in held {
            if keep(id, value) {
                active[id] = now
                continue
            }
            if !force, now - (active[id] ?? now) < idleLimit {
                continue
            }
            gone.append(id)
        }
        var dropping: [Value] = []
        for id in gone {
            if let value = held.removeValue(forKey: id) {
                released[id] = Released(value)
                dropping.append(value)
            }
            active.removeValue(forKey: id)
        }
        dropping.removeAll()
        released = released.filter { $0.value.value != nil }
        return gone.sorted()
    }
}
