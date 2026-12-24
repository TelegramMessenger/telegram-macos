import Foundation

public final class ChatLoomDrawnCache<Key: Hashable, Value> {
    @usableFromInline let limit: Int
    @usableFromInline let lock = NSLock()
    @usableFromInline var values: [Key: Value] = [:]

    public init(limit: Int) {
        self.limit = limit
    }

    @inlinable
    public func value(_ key: Key, _ make: () -> Value) -> Value {
        if let cached = cached(key) { return cached }
        let value = make()
        store(value, key)
        return value
    }

    @inlinable
    public func value(_ key: Key, _ make: () -> Value?) -> Value? {
        if let cached = cached(key) { return cached }
        guard let value = make() else { return nil }
        store(value, key)
        return value
    }

    @inlinable
    func cached(_ key: Key) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        return values[key]
    }

    @inlinable
    func store(_ value: Value, _ key: Key) {
        lock.lock()
        defer { lock.unlock() }
        if values.count >= limit { values.removeAll(keepingCapacity: true) }
        values[key] = value
    }
}
